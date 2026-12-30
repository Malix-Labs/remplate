def git-in [dir: string, ...args: string] {
    let res = do { ^git -C $dir ...$args } | complete
    if $res.exit_code != 0 {
        error make {msg: $"git ($args | str join ' ') failed in ($dir): ($res.stderr)"}
    }
    $res.stdout | str trim
}

def init-git-repo [dir: string] {
    mkdir $dir
    git-in $dir "init" "-b" "main" | ignore
    git-in $dir "config" "user.name" "Test User" | ignore
    git-in $dir "config" "user.email" "test@example.com" | ignore
    git-in $dir "config" "commit.gpgsign" "false" | ignore
}

def root-count [dir: string] {
    git-in $dir "rev-list" "--max-parents=0" "main" | lines | where {|l| $l != "" } | length
}

def run-remplate [script: string, ...args: string] {
    let res = do { ^nu $script ...$args } | complete
    if $res.exit_code != 0 {
        error make {
            msg: $"remplate ($args | str join ' ') failed:\nstdout: ($res.stdout)\nstderr: ($res.stderr)"
        }
    }
    $res.stdout | str trim | from json
}

def assert-eq [actual, expected, label: string] {
    if $actual != $expected {
        error make {msg: $"FAIL [($label)]: expected '($expected)', got '($actual)'"}
    }
    print $"  PASS: ($label)"
}

def main [] {
    let script = $env.PWD | path join "scripts" "main.nu"
    let tmp = (^mktemp -d | str trim)

    try {
        let tpl = $tmp | path join "Template"
        init-git-repo $tpl
        "v1\n" | save ($tpl | path join "shared.txt")
        "https://github.com/<USERNAME>/<REPOSITORY>\n" | save ($tpl | path join "SECURITY.md")
        "old-only\n" | save ($tpl | path join "deprecated.txt")
        git-in $tpl "add" "-A" | ignore
        git-in $tpl "commit" "-m" "T1: initial template" | ignore
        let t1_tree = (git-in $tpl "rev-parse" "HEAD^{tree}")

        print "Test 1: root-template auto-detection, sync T1->T2, merge, delete branch, sync T2->T3"
        let child1 = $tmp | path join "Child1"
        init-git-repo $child1
        cp ($tpl | path join "shared.txt") ($child1 | path join "shared.txt")
        cp ($tpl | path join "SECURITY.md") ($child1 | path join "SECURITY.md")
        cp ($tpl | path join "deprecated.txt") ($child1 | path join "deprecated.txt")
        git-in $child1 "add" "-A" | ignore
        git-in $child1 "commit" "-m" "Initial commit" | ignore
        (assert-eq
            (git-in $child1 "rev-parse" "HEAD^{tree}")
            $t1_tree
            "Child1 root tree matches Template T1 tree"
        )

        "https://github.com/Malix-Labs/Child1\n" | save --force ($child1 | path join "SECURITY.md")
        "hello app\n" | save ($child1 | path join "app.txt")
        git-in $child1 "add" "-A" | ignore
        git-in $child1 "commit" "-m" "feat: init Child1" | ignore

        let plan1 = (run-remplate $script $tpl "--dir" $child1 "--dry-run")
        (assert-eq
            $plan1.mode
            "template-root"
            "Case 1 detected as template-root"
        )
        (assert-eq
            $plan1.branch
            "root-template"
            "Case 1 defaults branch to root-template"
        )
        assert-eq $plan1.ref "main" "Case 1 auto-detected branch main"
        assert-eq $plan1.up_to_date true "Already up to date at T1"

        "v2\n" | save --force ($tpl | path join "shared.txt")
        "new-file\n" | save ($tpl | path join "extra.txt")
        rm ($tpl | path join "deprecated.txt")
        git-in $tpl "add" "-A" | ignore
        (git-in
            $tpl
            "commit"
            "-m"
            "T2: update shared, add extra, remove deprecated"
        ) | ignore
        let t2 = (git-in $tpl "rev-parse" "HEAD")

        run-remplate $script $tpl "--dir" $child1 | ignore
        git-in $child1 "merge" "--no-edit" "root-template" | ignore
        git-in $child1 "branch" "-D" "root-template" | ignore

        (assert-eq
            (root-count $child1)
            1
            "Case 1 keeps single root after T2 merge"
        )
        (assert-eq
            (open --raw ($child1 | path join "shared.txt") | str trim)
            "v2"
            "shared.txt updated to v2"
        )
        (assert-eq
            (open --raw ($child1 | path join "extra.txt") | str trim)
            "new-file"
            "extra.txt added"
        )
        (assert-eq
            (($child1 | path join "deprecated.txt") | path exists)
            false
            "deprecated.txt removed"
        )
        (assert-eq
            (open --raw ($child1 | path join "SECURITY.md") | str trim)
            "https://github.com/Malix-Labs/Child1"
            "placeholder replacement preserved"
        )
        (assert-eq
            (open --raw ($child1 | path join "app.txt") | str trim)
            "hello app"
            "app.txt preserved"
        )

        let plan2 = (run-remplate $script "--dir" $child1 "--dry-run")
        (assert-eq
            $plan2.up_to_date
            true
            "Up to date at T2 without passing template URL"
        )
        (assert-eq
            $plan2.from_rev
            ($t2 | str substring 0..<7)
            "Trailer tracked T2"
        )

        "v3\n" | save --force ($tpl | path join "shared.txt")
        git-in $tpl "add" "-A" | ignore
        git-in $tpl "commit" "-m" "T3: bump shared to v3" | ignore

        run-remplate $script "--dir" $child1 | ignore
        git-in $child1 "merge" "--no-edit" "root-template" | ignore
        (assert-eq
            (root-count $child1)
            1
            "Case 1 keeps single root after T3 merge"
        )
        (assert-eq
            (open --raw ($child1 | path join "shared.txt") | str trim)
            "v3"
            "shared.txt updated to v3"
        )

        print "Test 2: adopt mode preserves existing files, single root across T3 -> T4"
        let child2 = $tmp | path join "Child2"
        init-git-repo $child2
        "my legacy code\n" | save ($child2 | path join "legacy.rs")
        git-in $child2 "add" "-A" | ignore
        git-in $child2 "commit" "-m" "Initial unrelated repo" | ignore

        "more code\n" | save ($child2 | path join "feature.rs")
        git-in $child2 "add" "-A" | ignore
        git-in $child2 "commit" "-m" "feat: add feature" | ignore

        let adopt_plan = (run-remplate $script $tpl "--dir" $child2 "--dry-run")
        assert-eq $adopt_plan.mode "adopt" "Case 2 detected as adopt"
        (assert-eq
            $adopt_plan.branch
            "root-template"
            "Case 2 does not duplicate template in branch name"
        )

        run-remplate $script $tpl "--dir" $child2 | ignore
        git-in $child2 "merge" "--no-edit" "root-template" | ignore
        git-in $child2 "branch" "-D" "root-template" | ignore

        (assert-eq
            (root-count $child2)
            1
            "Case 2 keeps single root after adoption"
        )
        (assert-eq
            (open --raw ($child2 | path join "legacy.rs") | str trim)
            "my legacy code"
            "legacy.rs preserved"
        )
        (assert-eq
            (open --raw ($child2 | path join "feature.rs") | str trim)
            "more code"
            "feature.rs preserved"
        )
        (assert-eq
            (open --raw ($child2 | path join "shared.txt") | str trim)
            "v3"
            "Template shared.txt adopted"
        )

        "updated legacy code\n" | save --force ($child2 | path join "legacy.rs")
        git-in $child2 "add" "-A" | ignore
        git-in $child2 "commit" "-m" "refactor: update legacy" | ignore

        "v4\n" | save --force ($tpl | path join "shared.txt")
        rm ($tpl | path join "extra.txt")
        git-in $tpl "add" "-A" | ignore
        git-in $tpl "commit" "-m" "T4: bump shared to v4, remove extra" | ignore

        run-remplate $script $tpl "--dir" $child2 | ignore
        git-in $child2 "merge" "--no-edit" "root-template" | ignore

        (assert-eq
            (root-count $child2)
            1
            "Case 2 keeps single root after T4 sync"
        )
        (assert-eq
            (open --raw ($child2 | path join "legacy.rs") | str trim)
            "updated legacy code"
            "legacy.rs edits preserved"
        )
        (assert-eq
            (open --raw ($child2 | path join "shared.txt") | str trim)
            "v4"
            "shared.txt updated to v4"
        )
        (assert-eq
            (($child2 | path join "extra.txt") | path exists)
            false
            "extra.txt deleted cleanly"
        )

        print "Test 3: multiple upstream templates in one repository"
        let tpl2 = $tmp | path join "RustTemplate"
        init-git-repo $tpl2
        "rust-v1\n" | save ($tpl2 | path join "rustfmt.toml")
        git-in $tpl2 "add" "-A" | ignore
        git-in $tpl2 "commit" "-m" "R1: initial rust template" | ignore

        let r1 = (run-remplate $script $tpl2 "--dir" $child1)
        (assert-eq
            $r1.branch
            "root-template-rust"
            "Second template strips redundant template suffix"
        )
        git-in $child1 "merge" "--no-edit" "root-template-rust" | ignore
        git-in $child1 "branch" "-D" "root-template-rust" | ignore

        (assert-eq
            (root-count $child1)
            1
            "Multi-template keeps single root"
        )
        (assert-eq
            (open --raw ($child1 | path join "rustfmt.toml") | str trim)
            "rust-v1"
            "Second template file added"
        )
        (assert-eq
            (open --raw ($child1 | path join "shared.txt") | str trim)
            "v3"
            "Primary template file untouched"
        )

        "rust-v2\n" | save --force ($tpl2 | path join "rustfmt.toml")
        git-in $tpl2 "add" "-A" | ignore
        git-in $tpl2 "commit" "-m" "R2: bump rustfmt" | ignore

        run-remplate $script $tpl2 "--dir" $child1 | ignore
        git-in $child1 "merge" "--no-edit" "root-template-rust" | ignore
        (assert-eq
            (open --raw ($child1 | path join "rustfmt.toml") | str trim)
            "rust-v2"
            "Second template updated independently"
        )
        (assert-eq
            (open --raw ($child1 | path join "shared.txt") | str trim)
            "v3"
            "Primary template still at v3"
        )

        print "Test 4: --push pushes to origin and --repo validates flags"
        let bare = $tmp | path join "child1-origin.git"
        git-in $tmp "init" "--bare" $bare | ignore
        git-in $child1 "remote" "add" "origin" $bare | ignore
        git-in $child1 "push" "origin" "main" | ignore

        "v5\n" | save --force ($tpl | path join "shared.txt")
        git-in $tpl "add" "-A" | ignore
        git-in $tpl "commit" "-m" "T5: bump shared to v5" | ignore
        let push_plan = (run-remplate $script $tpl "--dir" $child1 "--push")
        assert-eq $push_plan.up_to_date false "T5 detected update"
        (assert-eq
            (git-in $bare "rev-parse" "--short=7" "refs/heads/root-template")
            $push_plan.commit
            "--push updated origin root-template"
        )

        let bad_repo = do { ^nu $script $tpl "--repo" "owner/repo" } | complete
        (assert-eq
            ($bad_repo.exit_code != 0)
            true
            "--repo requires --push, --pr, or --dry-run"
        )
        let conflict = do { ^nu $script $tpl "--repo" "owner/repo" "--dir" $child1 "--push" } | complete
        (assert-eq
            ($conflict.exit_code != 0)
            true
            "--repo and --dir conflict"
        )

        print "Test 5: --exclude keeps excluded paths identical to target base (main)"
        mkdir ($child1 | path join ".github/workflows")
        "custom-ci\n" | save --force ($child1 | path join ".github/workflows/ci.yml")
        "extra-wf\n" | save --force ($child1 | path join ".github/workflows/extra.yml")
        git-in $child1 "add" "-A" | ignore
        git-in $child1 "commit" "-m" "child: customize workflows" | ignore

        mkdir ($tpl | path join ".github/workflows")
        "tpl-ci-v6\n" | save --force ($tpl | path join ".github/workflows/ci.yml")
        "v6\n" | save --force ($tpl | path join "shared.txt")
        git-in $tpl "add" "-A" | ignore
        git-in $tpl "commit" "-m" "T6: update shared and workflow" | ignore

        let excl_plan = (
            (run-remplate
                $script
                $tpl
                "--dir"
                $child1
                "--exclude"
                ".github/workflows"
            )
        )
        assert-eq $excl_plan.up_to_date false "T6 detected update"
        (assert-eq
            (git-in $child1 "diff" "--name-only" "main" "root-template" "--" ".github/workflows")
            ""
            "--exclude keeps .github/workflows identical to main"
        )
        git-in $child1 "merge" "--no-edit" "root-template" | ignore
        (assert-eq
            (open --raw ($child1 | path join "shared.txt") | str trim)
            "v6"
            "Non-excluded file updated via merge"
        )
        (assert-eq
            (open --raw ($child1 | path join ".github/workflows/ci.yml") | str trim)
            "custom-ci"
            "Excluded workflow preserved on merge"
        )
        (assert-eq
            (open --raw ($child1 | path join ".github/workflows/extra.yml") | str trim)
            "extra-wf"
            "Repo-only workflow under excluded dir preserved"
        )

        print "Test 6: .config/remplate.toml provides SSoT defaults and merges excludes with --exclude"
        mkdir ($child1 | path join ".config")
        [
            'branch = "cfg-sync"'
            'trailer = "Co-authored-by: Config Bot <cfg@example.com>"'
            'exclude = [".github/workflows"]'
        ] | str join "\n" | save --force ($child1 | path join ".config/remplate.toml")
        "keep-local\n" | save --force ($child1 | path join "keep.txt")
        git-in $child1 "add" "-A" | ignore
        git-in $child1 "commit" "-m" "child: add .config/remplate.toml" | ignore

        "tpl-ci-v7\n" | save --force ($tpl | path join ".github/workflows/ci.yml")
        "tpl-keep-v7\n" | save --force ($tpl | path join "keep.txt")
        "v7\n" | save --force ($tpl | path join "shared.txt")
        git-in $tpl "add" "-A" | ignore
        (git-in
            $tpl
            "commit"
            "-m"
            "T7: update shared, keep, and workflow"
        ) | ignore

        let cfg_plan = (
            (run-remplate
                $script
                $tpl
                "--dir"
                $child1
                "--exclude"
                "keep.txt"
            )
        )
        assert-eq $cfg_plan.branch "cfg-sync" "Config branch applied"
        assert-eq $cfg_plan.up_to_date false "T7 detected update"
        (assert-eq
            (git-in $child1 "diff" "--name-only" "main" "cfg-sync" "--" ".github/workflows")
            ""
            "Config exclude preserved alongside CLI --exclude"
        )
        (assert-eq
            (git-in $child1 "diff" "--name-only" "main" "cfg-sync" "--" "keep.txt")
            ""
            "CLI --exclude applied alongside config exclude"
        )
        let cfg_msg = (git-in $child1 "log" "-1" "--format=%B" "cfg-sync")
        (assert-eq
            ($cfg_msg | str contains "Co-authored-by: Config Bot <cfg@example.com>")
            true
            "Config trailer included in sync commit"
        )
        let override_plan = (
            (run-remplate
                $script
                $tpl
                "--dir"
                $child1
                "--branch"
                "cli-sync"
                "--dry-run"
            )
        )
        (assert-eq
            $override_plan.branch
            "cli-sync"
            "CLI --branch overrides config branch"
        )

        'bogus = true' | save --force ($child1 | path join ".config/remplate.toml")
        git-in $child1 "add" ".config/remplate.toml" | ignore
        git-in $child1 "commit" "-m" "child: invalid config key" | ignore
        let bad_cfg = do { ^nu $script $tpl "--dir" $child1 "--dry-run" } | complete
        (assert-eq
            ($bad_cfg.exit_code != 0)
            true
            "Unknown key in .config/remplate.toml fails"
        )
        (assert-eq
            ($bad_cfg.stderr | str contains "bogus")
            true
            "Unknown key error names offending key"
        )

        print "All remplate unit tests passed!"
    } catch {|err|
        rm -rf $tmp
        error make $err
    }

    rm -rf $tmp
}
