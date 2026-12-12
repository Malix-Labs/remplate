def git-run [dir: string, ...args: string] {
    let res = do { ^git -C $dir ...$args } | complete
    if $res.exit_code != 0 {
        error make {msg: $"git ($args | str join ' ') failed: ($res.stderr | str trim)"}
    }
    $res.stdout | str trim
}

def git-run-stdin [dir: string, stdin: string, ...args: string] {
    let res = (
        do {
            $stdin | ^git -C $dir ...$args
        }
        | complete
    )
    if $res.exit_code != 0 {
        error make {msg: $"git ($args | str join ' ') failed: ($res.stderr | str trim)"}
    }
    $res.stdout | str trim
}

def git-try [dir: string, ...args: string] {
    do { ^git -C $dir ...$args } | complete
}

def short-sha [sha: string] {
    $sha | str substring 0..<7
}

def detect-default-branch [dir: string, url: string] {
    let res = (git-try $dir "ls-remote" "--symref" $url "HEAD")
    if $res.exit_code == 0 {
        let sym = (
			$res.stdout
			| lines
			| where {|line| $line | str starts-with "ref: refs/heads/" }
		)
        if not ($sym | is-empty) {
            return (
				$sym.0
				| split row "\t"
				| get 0
				| str replace "ref: refs/heads/" ""
			)
        }
    }
    "main"
}

def cleanup-remplate-refs [dir: string] {
    let refs = (git-try $dir "for-each-ref" "--format=%(refname)" "refs/remplate/")
    if $refs.exit_code == 0 {
        for ref in ($refs.stdout | lines | where {|r| ($r | str trim) != "" }) {
            git-try $dir "update-ref" "-d" $ref | ignore
        }
    }
}

def build-overlay-tree [
    dir: string
    base_tree: string
    target_tree: string
    last_rev: string
] {
    let tmp_dir = (^mktemp -d | str trim)
    let tmp_idx = $tmp_dir | path join "index"

    let result = (
		try {
			with-env { GIT_INDEX_FILE: $tmp_idx } {
				git-run $dir "read-tree" $base_tree | ignore

				if $last_rev != "" {
					let deleted = (
						git-run $dir "diff" "--name-only" "--diff-filter=D" $last_rev $target_tree
						| lines
						| where {|p| $p != "" }
					)
					for path in $deleted {
						git-try $dir "update-index" "--force-remove" $path | ignore
					}

					let changed = (
						git-run $dir "diff" "--name-only" "--diff-filter=ACMRT" $last_rev $target_tree
						| lines
						| where {|p| $p != "" }
					)
					if not ($changed | is-empty) {
						let entries = (git-run $dir "ls-tree" "-r" $target_tree "--" ...$changed)
						if $entries != "" {
							git-run-stdin $dir $entries "update-index" "--index-info" | ignore
						}
					}
				} else {
					let entries = (git-run $dir "ls-tree" "-r" $target_tree)
					if $entries != "" {
						git-run-stdin $dir $entries "update-index" "--index-info" | ignore
					}
				}

				git-run $dir "write-tree"
			}
		} catch {|err|
			rm -rf $tmp_dir
			error make $err
		}
	)

    rm -rf $tmp_dir
    $result
}

def find-last-sync [dir: string, target_base: string, template: string] {
    let sep = "\u{1f}"
    let fmt = $"%H%x1f%\(trailers:key=Template-Repo,valueonly,separator=\)%x1f%\(trailers:key=Template-Rev,valueonly,separator=\)%x1f%\(trailers:key=Template-Ref,valueonly,separator=\)%x1f%\(trailers:key=Template-Mode,valueonly,separator=\)"
    let rows = (
		git-run $dir "log" $target_base "--grep=^Template-Rev: " $"--format=($fmt)"
		| lines
		| where {|line| $line != "" }
		| each {|line|
			let cols = $line | split row $sep
			{
				commit: ($cols | get -o 0 | default "" | str trim)
				repo: ($cols | get -o 1 | default "" | str trim)
				rev: ($cols | get -o 2 | default "" | str trim)
				ref: ($cols | get -o 3 | default "" | str trim)
				mode: ($cols | get -o 4 | default "" | str trim)
			}
		}
		| where {|r| $r.rev != "" }
	)

    let matched = if $template != "" {
        $rows | where {|r| $r.repo == $template }
    } else {
        $rows
    }

    if ($matched | is-empty) {
        null
    } else {
        $matched | first
    }
}

def template-slug [url: string] {
    $url
    | str trim --right --char "/"
    | path basename
    | str replace --regex '\.git$' ""
    | str lowercase
    | str replace --regex '^template[-_.]?' ""
    | str replace --regex '[-_.]?template$' ""
    | str replace --all --regex '[^a-z0-9._-]+' "-"
    | str trim --char "-"
}

export def main [
	template?: string # Git URL, remote name, or local path to the upstream template repository
	--ref: string = "" # Upstream branch (auto-detected when omitted)
	--branch: string = "" # Local sync branch (defaults to root-template or root-template-<name>)
	--base: string = "" # Target branch in this repository (defaults to current branch)
	--trailer: string = "" # Optional extra commit trailer (e.g. "Co-authored-by: Name <email>")
	--dry-run # Print sync plan as JSON without modifying git refs
	--dir: string = "." # Path to target git repository
] {
    let target_base = if $base != "" {
        $base
    } else {
        git-run $dir "rev-parse" "--abbrev-ref" "HEAD"
    }

    let tpl_arg = $template | default ""
    let last_sync = (find-last-sync $dir $target_base $tpl_arg)

    mut last_rev = $last_sync.rev? | default ""
    let last_repo = $last_sync.repo? | default ""
    let last_ref = $last_sync.ref? | default ""
    let last_mode = $last_sync.mode? | default ""

    let tpl_url = if $tpl_arg != "" { $tpl_arg } else { $last_repo }
    if $tpl_url == "" {
        error make {
            msg: "No upstream template specified and no previous Template-Repo trailer found."
        }
    }

    cleanup-remplate-refs $dir
    let ref_hint = if $ref != "" { $ref } else { $last_ref }

    try {
        if $ref_hint != "" {
            (git-run
                $dir
                "fetch"
                "--no-tags"
                "--quiet"
                $tpl_url
                $"+refs/heads/($ref_hint):refs/remplate/heads/($ref_hint)"
            ) | ignore
        } else {
            (git-run
                $dir
                "fetch"
                "--no-tags"
                "--quiet"
                $tpl_url
                "+refs/heads/*:refs/remplate/heads/*"
            ) | ignore
        }

        mut parent = ""
        mut mode = ""
        mut resolved_ref = $ref_hint

        if $last_sync != null {
            $parent = $last_sync.commit
            $mode = if $last_mode != "" { $last_mode } else { "template-root" }
            if $resolved_ref == "" {
                $resolved_ref = (detect-default-branch $dir $tpl_url)
            }
        } else {
            let root = (
                (git-run
                    $dir
                    "rev-list"
                    "--max-parents=0"
                    $target_base
                )
                | lines
                | last
            )
            let root_tree = (git-run $dir "rev-parse" $"($root)^{tree}")

            let fetched_refs = (
				git-run $dir "for-each-ref" "--format=%(refname)" "refs/remplate/heads/"
				| lines
				| where {|r| $r != "" }
			)
            mut matched_commit = ""
            mut matched_branch = ""
            for fref in $fetched_refs {
                let bname = $fref | str replace "refs/remplate/heads/" ""
                let hit = (
					git-run $dir "log" $fref "--format=%H %T"
					| lines
					| where {|line| ($line | split row " " | get 1) == $root_tree }
				)
                if not ($hit | is-empty) {
                    $matched_commit = ($hit.0 | split row " " | get 0)
                    $matched_branch = $bname
                    if ($bname == "main") or ($bname | str starts-with "release/") {
                        break
                    }
                }
            }

            $parent = $root
            if $matched_commit != "" {
                $mode = "template-root"
                $last_rev = $matched_commit
                if $resolved_ref == "" {
                    $resolved_ref = $matched_branch
                }
            } else {
                $mode = "adopt"
                if $resolved_ref == "" {
                    $resolved_ref = (detect-default-branch $dir $tpl_url)
                }
            }
        }

        let slug = (template-slug $tpl_url)
        let resolved_branch = if $branch != "" {
            $branch
        } else if ($mode == "template-root") or ($slug == "") {
            "root-template"
        } else {
            $"root-template-($slug)"
        }

        let target_rev = (git-run $dir "rev-parse" $"refs/remplate/heads/($resolved_ref)")
        let target_tree = (git-run $dir "rev-parse" $"($target_rev)^{tree}")
        let short_target = (short-sha $target_rev)

        let plan = {
            template: $tpl_url
            ref: $resolved_ref
            mode: $mode
            base: $target_base
            branch: $resolved_branch
            parent: (short-sha $parent)
            from_rev: (if $last_rev == "" { null } else { short-sha $last_rev })
            to_rev: $short_target
            up_to_date: ($last_rev == $target_rev)
        }

        if $dry_run or ($last_rev == $target_rev) {
            cleanup-remplate-refs $dir
            print ($plan | to json)
            return
        }

        let new_tree = if $mode == "template-root" {
            $target_tree
        } else {
            let parent_tree = (git-run $dir "rev-parse" $"($parent)^{tree}")
            (build-overlay-tree
                $dir
                $parent_tree
                $target_tree
                $last_rev
            )
        }

        let extra_trailer = if $trailer != "" { $"($trailer)\n" } else { "" }
        let commit_msg = $"chore\(template\): sync ($tpl_url)@($resolved_ref) \(($short_target)\)\n\nTemplate-Repo: ($tpl_url)\nTemplate-Ref: ($resolved_ref)\nTemplate-Rev: ($target_rev)\nTemplate-Mode: ($mode)\n($extra_trailer)"

        let gpgsign = (git-try $dir "config" "--type=bool" "commit.gpgsign")
        let sign_args = if ($gpgsign.exit_code == 0) and (($gpgsign.stdout | str trim) == "true") {
            ["-S"]
        } else {
            []
        }

        let new_commit = (
            (git-run-stdin
                $dir
                $commit_msg
                "commit-tree"
                $new_tree
                "-p"
                $parent
                ...$sign_args
            )
        )

        (git-run
            $dir
            "update-ref"
            $"refs/heads/($resolved_branch)"
            $new_commit
        ) | ignore
        cleanup-remplate-refs $dir

        print ($plan | insert commit (short-sha $new_commit) | to json)
    } catch {|err|
        cleanup-remplate-refs $dir
        error make $err
    }
}
