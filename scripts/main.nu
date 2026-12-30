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

def gh-run [dir: string, ...args: string] {
    cd $dir
    let res = do { ^gh ...$args } | complete
    if $res.exit_code != 0 {
        error make {msg: $"gh ($args | str join ' ') failed: ($res.stderr | str trim)"}
    }
    $res.stdout | str trim
}

# Forge-specific URL extraction (currently GitHub only). Add other forges (e.g. GitLab, Forgejo/Codeberg)
# here and in `format-pr-body` when making PR formatting forge-agnostic.
def github-repo-slug [url: string] {
    let trimmed = $url | str trim --right --char "/" | str replace --regex '\.git$' ""
    let parsed = (
        $trimmed
        | parse --regex '^(?:https://github\.com/|git@github\.com:|ssh://git@github\.com/)([^/]+/[^/]+)$'
    )
    if ($parsed | is-empty) {
        null
    } else {
        $parsed.0.capture0
    }
}

def format-pr-body [
    tpl_url: string
    resolved_ref: string
    mode: string
    from_label: string
    short_target: string
] {
    let slug = (github-repo-slug $tpl_url)
    if $slug == null {
        return $"Syncs upstream template updates from `($tpl_url)@($resolved_ref)` \(`($short_target)`\).\n\n- **Mode**: `($mode)`\n- **From**: `($from_label)`\n- **To**: `($short_target)`"
    }

    # Emit bare GitHub URLs instead of Markdown hyperlinks: GitHub auto-renders them as styled
    # chips (repo@rev, short SHAs, compare links). Non-GitHub URLs fall back to backticks above.
    let base_url = $"https://github.com/($slug)"
    let ref_link = $"($base_url)/tree/($resolved_ref)"
    let to_link = $"($base_url)/commit/($short_target)"
    let from_md = if $from_label == "initial" {
        "`initial`"
    } else {
        $"($base_url)/commit/($from_label)"
    }
    let rev_link = if $from_label == "initial" {
        $to_link
    } else {
        $"($base_url)/compare/($from_label)...($short_target)"
    }

    $"Syncs upstream template updates from ($ref_link) \(($rev_link)\).\n\n- **Mode**: `($mode)`\n- **From**: ($from_md)\n- **To**: ($to_link)"
}

def push-and-pr [
    dir: string
    branch: string
    base: string
    parent: string
    commit: string
    tpl_url: string
    resolved_ref: string
    mode: string
    from_label: string
    short_target: string
    create_pr: bool
] {
    (git-try
        $dir
        "fetch"
        "origin"
        $"+refs/heads/($branch):refs/remotes/origin/($branch)"
    ) | ignore
    let push_res = (
        (git-try
            $dir
            "push"
            "origin"
            $branch
            "--force-with-lease"
            "--no-force-if-includes"
        )
    )
    if $push_res.exit_code != 0 {
        let stderr = $push_res.stderr | str trim
        if $stderr =~ 'without .?workflows.? permission' {
            let wf_files = (
                git-run $dir "diff" "--name-only" $parent $commit "--" ".github/workflows"
                | lines
                | where {|f| $f != "" }
            )
            let wf_section = if ($wf_files | is-empty) {
                ""
            } else {
                $"\nWorkflow files changed in this sync:\n($wf_files | each {|f| $'- `($f)`' } | str join "\n")\n"
            }
            let gh_repo = $env.GITHUB_REPOSITORY? | default ""
            let action_repo = $env.GITHUB_ACTION_REPOSITORY? | default "Malix-Labs/remplate"
            let rerun_hint = if $gh_repo != "" {
                $"\nRe-run locally with:\n\n```sh\nnix run github:($action_repo) -- --pr --repo ($gh_repo) --ref ($resolved_ref) --branch ($branch) ($tpl_url)\n```\n"
            } else {
                "\nRe-run locally with credentials that have `workflows` permission.\n"
            }
            let msg = $"Push rejected because the token lacks `workflows` permission.\n\n($stderr)\n($wf_section)($rerun_hint)\nPermanent fix: configure a GitHub App \(`app-client-id` + `secrets.app-private-key`\) or a PAT \(`secrets.REMPLATE_TOKEN`\) with `contents: write`, `pull-requests: write`, and `workflows: write`."
            return {pr_url: null, pr_action: null, error: $msg}
        }
        error make {msg: $"git push origin ($branch) --force-with-lease failed: ($stderr)"}
    }

    if not $create_pr {
        return {pr_url: null, pr_action: null, error: null}
    }

    let title = $"chore\(template\): sync ($tpl_url)@($resolved_ref) \(($short_target)\)"
    let body = (format-pr-body $tpl_url $resolved_ref $mode $from_label $short_target)
    let existing = (
        gh-run $dir "pr" "list" "--head" $branch "--base" $base "--state" "open" "--json" "number,url"
        | from json
    )
    if not ($existing | is-empty) {
        let pr = $existing.0
        (gh-run
            $dir
            "pr"
            "edit"
            ($pr.number | into string)
            "--title"
            $title
            "--body"
            $body
        ) | ignore
        {pr_url: $pr.url, pr_action: "updated", error: null}
    } else {
        let url = (gh-run
            $dir
            "pr"
            "create"
            "--base"
            $base
            "--head"
            $branch
            "--title"
            $title
            "--body"
            $body
        )
        {pr_url: $url, pr_action: "opened", error: null}
    }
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

const CONFIG_PATH = ".config/remplate.toml"

const CONFIG_KEYS = [
    "template"
    "ref"
    "branch"
    "base"
    "trailer"
    "exclude"
]

def empty-config [] {
    {
        template: ""
        ref: ""
        branch: ""
        base: ""
        trailer: ""
        exclude: []
    }
}

def load-config [dir: string, target_base: string] {
    let res = git-try $dir "show" $"($target_base):($CONFIG_PATH)"
    if $res.exit_code != 0 {
        return (empty-config)
    }

    let raw = try {
        $res.stdout | from toml
    } catch {|err|
        error make {msg: $"Invalid TOML in ($CONFIG_PATH): ($err.msg)"}
    }

    if ($raw | describe) !~ '^record' {
        error make {msg: $"($CONFIG_PATH) must be a TOML table."}
    }

    let unknown = $raw | columns | where {|k| $k not-in $CONFIG_KEYS }
    if not ($unknown | is-empty) {
        error make {msg: $"Unknown key\(s\) in ($CONFIG_PATH): ($unknown | str join ', ')"}
    }

    for key in ["template", "ref", "branch", "base", "trailer"] {
        if $key in $raw {
            let val = $raw | get $key
            if ($val | describe) != "string" {
                error make {msg: $"($CONFIG_PATH): '($key)' must be a string."}
            }
        }
    }

    let exclude_list = if "exclude" in $raw {
        let val = $raw | get "exclude"
        if ($val | describe) !~ '^(list|table)' {
            error make {msg: $"($CONFIG_PATH): 'exclude' must be a list of strings."}
        }
        $val | each {|item|
            if ($item | describe) != "string" {
                error make {msg: $"($CONFIG_PATH): 'exclude' entries must be strings."}
            }
            $item | str trim
        } | where {|p| $p != "" }
    } else {
        []
    }

    {
        template: (
            $raw
            | get -o "template"
            | default ""
            | str trim
        )
        ref: (
            $raw
            | get -o "ref"
            | default ""
            | str trim
        )
        branch: (
            $raw
            | get -o "branch"
            | default ""
            | str trim
        )
        base: (
            $raw
            | get -o "base"
            | default ""
            | str trim
        )
        trailer: (
            $raw
            | get -o "trailer"
            | default ""
            | str trim
        )
        exclude: $exclude_list
    }
}

def is-excluded [path: string, excludes: list<string>] {
    $excludes | any {|pat|
        let norm = $pat | str trim --right --char "/"
        ($path == $norm) or ($path | str starts-with $"($norm)/")
    }
}

def parse-excludes [raw: string] {
    $raw
    | split row --regex '[\n,]'
    | each {|p| $p | str trim }
    | where {|p| $p != "" }
}

def build-overlay-tree [
    dir: string
    base_tree: string
    target_tree: string
    last_rev: string
    excludes: list<string> = []
    target_base_tree: string = ""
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
						| where {|p| ($p != "") and (not (is-excluded $p $excludes)) }
					)
					for path in $deleted {
						git-try $dir "update-index" "--force-remove" $path | ignore
					}

					let changed = (
						git-run $dir "diff" "--name-only" "--diff-filter=ACMRT" $last_rev $target_tree
						| lines
						| where {|p| ($p != "") and (not (is-excluded $p $excludes)) }
					)
					if not ($changed | is-empty) {
						let entries = (git-run $dir "ls-tree" "-r" $target_tree "--" ...$changed)
						if $entries != "" {
							git-run-stdin $dir $entries "update-index" "--index-info" | ignore
						}
					}
				} else if $base_tree != $target_tree {
					let entries = (
						git-run $dir "ls-tree" "-r" $target_tree
						| lines
						| where {|line|
							if $line == "" {
								false
							} else {
								let p = $line | split row "\t" | last
								not (is-excluded $p $excludes)
							}
						}
						| str join "\n"
					)
					if $entries != "" {
						git-run-stdin $dir $entries "update-index" "--index-info" | ignore
					}
				}

				if (not ($excludes | is-empty)) and ($target_base_tree != "") {
					let existing_excluded = (
						git-run $dir "ls-files"
						| lines
						| where {|p| ($p != "") and (is-excluded $p $excludes) }
					)
					for path in $existing_excluded {
						git-try $dir "update-index" "--force-remove" $path | ignore
					}

					let kept_entries = (
						git-run $dir "ls-tree" "-r" $target_base_tree
						| lines
						| where {|line|
							if $line == "" {
								false
							} else {
								let p = $line | split row "\t" | last
								is-excluded $p $excludes
							}
						}
						| str join "\n"
					)
					if $kept_entries != "" {
						git-run-stdin $dir $kept_entries "update-index" "--index-info" | ignore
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
	--exclude: string = "" # Comma- or newline-separated paths (files or directories) to leave untouched
	--trailer: string = "" # Optional extra commit trailer (e.g. "Co-authored-by: Name <email>")
	--repo: string = "" # GitHub repository (owner/repo) to clone into a temp dir and sync
	--push # Push the sync branch to origin with --force-with-lease
	--pr # Push and open/update a GitHub Pull Request (implies --push)
	--dry-run # Print sync plan as JSON without modifying git refs or pushing
	--dir: string = "." # Path to target git repository
] {
    let do_push = ($push or $pr)
    if ($repo != "") and (not $do_push) and (not $dry_run) {
        error make {
            msg: "--repo requires --push, --pr, or --dry-run (otherwise the temp clone would be discarded)."
        }
    }
    if ($repo != "") and ($dir != ".") {
        error make {msg: "Cannot specify both --repo and --dir."}
    }

    let tmp_clone = if $repo != "" {
        ^mktemp -d | str trim
    } else {
        ""
    }
    let work_dir = if $repo != "" {
        $tmp_clone | path join "repo"
    } else {
        $dir
    }

    try {
        if $repo != "" {
            let clone_res = do { ^gh repo clone $repo $work_dir } | complete
            if $clone_res.exit_code != 0 {
                error make {
                    msg: $"gh repo clone ($repo) failed: ($clone_res.stderr | str trim)"
                }
            }
        }
        let err_msg = (sync-repo
            $work_dir
            ($template | default "")
            $ref
            $branch
            $base
            $exclude
            $trailer
            $do_push
            $pr
            $dry_run
        )
        if $tmp_clone != "" {
            rm -rf $tmp_clone
        }
        if $err_msg != null {
            print --stderr $err_msg
            exit 1
        }
    } catch {|err|
        if $tmp_clone != "" {
            rm -rf $tmp_clone
        }
        error make $err
    }
}

def sync-repo [
    dir: string
    tpl_arg: string
    ref: string
    branch: string
    base: string
    exclude: string
    trailer: string
    do_push: bool
    create_pr: bool
    dry_run: bool
] {
    let head_base = if $base != "" {
        $base
    } else {
        git-run $dir "rev-parse" "--abbrev-ref" "HEAD"
    }

    let cfg = (load-config $dir $head_base)
    let target_base = if $base != "" {
        $base
    } else if $cfg.base != "" {
        $cfg.base
    } else {
        $head_base
    }

    let effective_tpl_arg = if $tpl_arg != "" { $tpl_arg } else { $cfg.template }
    let effective_ref = if $ref != "" { $ref } else { $cfg.ref }
    let effective_branch = if $branch != "" { $branch } else { $cfg.branch }
    let effective_trailer = if $trailer != "" { $trailer } else { $cfg.trailer }

    let last_sync = (find-last-sync $dir $target_base $effective_tpl_arg)

    mut last_rev = $last_sync.rev? | default ""
    let last_repo = $last_sync.repo? | default ""
    let last_ref = $last_sync.ref? | default ""
    let last_mode = $last_sync.mode? | default ""

    let tpl_url = if $effective_tpl_arg != "" { $effective_tpl_arg } else { $last_repo }
    if $tpl_url == "" {
        error make {
            msg: "No upstream template specified and no previous Template-Repo trailer found."
        }
    }

    cleanup-remplate-refs $dir
    let ref_hint = if $effective_ref != "" { $effective_ref } else { $last_ref }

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
        let resolved_branch = if $effective_branch != "" {
            $effective_branch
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
            return null
        }

        let excludes = ([
            ...$cfg.exclude
            ...(parse-excludes $exclude)
        ] | uniq)
        let new_tree = if ($mode == "template-root") and ($excludes | is-empty) {
            $target_tree
        } else {
            let base_tree = if $mode == "template-root" {
                $target_tree
            } else {
                git-run $dir "rev-parse" $"($parent)^{tree}"
            }
            let target_base_tree = (git-run $dir "rev-parse" $"($target_base)^{tree}")
            (build-overlay-tree
                $dir
                $base_tree
                $target_tree
                (if $mode == "template-root" { "" } else { $last_rev })
                $excludes
                $target_base_tree
            )
        }

        let extra_trailer = if $effective_trailer != "" { $"($effective_trailer)\n" } else { "" }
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

        let output = $plan | insert commit (short-sha $new_commit)
        let pr_result = if $do_push {
            let from_label = if $last_rev == "" { "initial" } else { short-sha $last_rev }
            (push-and-pr
                $dir
                $resolved_branch
                $target_base
                $parent
                $new_commit
                $tpl_url
                $resolved_ref
                $mode
                $from_label
                $short_target
                $create_pr
            )
        } else {
            {pr_url: null, pr_action: null, error: null}
        }
        if $pr_result.error != null {
            return $pr_result.error
        }
        let output = if $pr_result.pr_url != null {
            $output | insert pr_url $pr_result.pr_url | insert pr_action $pr_result.pr_action
        } else {
            $output
        }

        print ($output | to json)
        null
    } catch {|err|
        cleanup-remplate-refs $dir
        error make $err
    }
}
