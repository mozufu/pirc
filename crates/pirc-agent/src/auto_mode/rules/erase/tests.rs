use super::*;

const HOME: &str = "/nonexistent-pirc-test/home";

fn check(command: &str, cwd: &str, roots: &[String], home: &str) -> Option<Erases> {
    erases(
        command,
        &RuleContext {
            cwd,
            roots,
            protected_paths: &[],
            home: Some(home),
            deny: &[],
        },
    )
}

fn workspace() -> String {
    format!("{HOME}/code/repo")
}

fn found(command: &str) -> Option<Erases> {
    check(command, &workspace(), &[workspace()], HOME)
}

fn refused(commands: &[&str]) {
    for command in commands {
        let found = found(command);
        assert!(
            matches!(found, Some(Erases::Everything(_))),
            "{command:?}: {found:?}"
        );
    }
}

fn asked(commands: &[&str]) {
    for command in commands {
        assert_eq!(
            found(command),
            Some(Erases::Workspace(workspace())),
            "{command:?}"
        );
    }
}

fn passed(commands: &[&str]) {
    for command in commands {
        assert_eq!(found(command), None, "{command:?}");
    }
}

#[test]
fn refuses_to_erase_the_home_folder() {
    refused(&[
        "rm -rf ~",
        "rm -rf ~/",
        "rm -r -f ~/.",
        "rm ~ -rf",
        "rm -rf -- ~",
        "rm -rf $HOME",
        "rm -rf \"$HOME\"",
        "rm -rf \"${HOME}/\"",
        "rm -rf ${HOME:?}/*",
        "rm -rf ~/*",
        "rm -rf ~/* ~/.*",
        "rm -rf ~/{*,.*}",
        "rm -rf ~/.[!.]*",
        "rm -rf ~/**",
        "rm -rf ../..",
        "rm -rf ../../*",
        "rm -rf ~/code/../",
        "rm -rf /nonexistent-pirc-test/home",
        "rm -rf /nonexistent-pirc-test",
        "rm -rf /nonexistent-pirc-test/h*",
        "cd ~ && rm -rf *",
        "cd; rm -rf -- *",
        "cd ~; ls; rm -rf .",
        "(cd ~ && rm -rf ./*)",
        "D=~; rm -rf \"$D\"",
        "DIR=$HOME/code/..; rm -rf $DIR/*",
        "for f in ~/*; do rm -rf \"$f\"; done",
        "if true; then rm -rf ~; fi",
        "true || rm -rf ~",
        "echo start $(date); rm -rf ~",
        "echo $(rm -rf ~)",
        "echo `rm -rf ~`",
        "rm -rf $(echo ~)",
        "find ~ -delete",
        "find ~ -mindepth 1 -delete",
        "find ~ -type f -delete",
        "find ~ -delete -name '*.log'",
        "find ~ ! -name keep -delete",
        "find ~ -mtime +30 -delete",
        "find ~ -exec rm -rf {} +",
        "find ~ -maxdepth 1 -exec sh -c 'rm -rf \"$1\"' _ {} \\;",
        "find ~ -print0 | xargs -0 rm -rf",
        "ls -A ~ | xargs rm -rf",
        "echo ~/* | xargs -n 1 rm -rf",
        "rsync -a --delete empty/ ~/",
        "mv ~ /elsewhere",
        "shred -u ~/*",
        "npx rimraf ~",
    ]);
}

#[test]
fn refuses_to_erase_the_system() {
    refused(&[
        "rm -rf /",
        "rm -rf /*",
        "rm -rf //",
        "rm -rf /.",
        "rm -rf /../",
        "rm -rf --no-preserve-root /",
        "rm --no-preserve-root -rf /",
        "/bin/rm -rf /",
        "\\rm -rf /",
        "'rm' -rf '/'",
        "r\"m\" -rf /",
        "sudo rm -rf /",
        "sudo -u root -- rm -rf /*",
        "sudo env FOO=1 nice -n 5 rm -rf /",
        "nohup timeout -s KILL 10 rm -rf / &",
        "sh -c 'rm -rf /'",
        "bash -lc \"cd / && rm -rf *\"",
        "sudo bash -c 'sh -c \"rm -rf /\"'",
        "eval 'rm -rf /'",
        "eval rm -rf /",
        "echo 'rm -rf /' | sh",
        "bash <<< 'rm -rf /'",
        "bash <<'EOF'\nset -e\nrm -rf /\nEOF",
        "busybox rm -rf /",
        "f() { rm -rf /; }; f",
        "rm -rf /etc",
        "rm -rf /usr/",
        "rm -rf /usr/bin/*",
        "rm -rf /us*",
        "rm -rf /{bin,sbin}",
        "rm -rf /var/lib",
        "rm -rf /home",
        "rm -rf /home/somebody",
        "rm -rf /home/somebody/*",
        "rm -rf ~root",
        "rm -rf /System",
        "rm -rf /Applications /Library",
        "rm -rf /Users/somebody",
        "find / -delete",
        "find / -xdev -type f -delete",
        "cd /etc && rm -rf ./*",
        "mv /usr /tmp/usr",
    ]);
}

#[test]
fn refuses_to_erase_a_disk() {
    refused(&[
        "mkfs /dev/sda",
        "mkfs.ext4 -F /dev/sda1",
        "sudo mkfs.xfs /dev/nvme0n1p2",
        "newfs_apfs /dev/disk2",
        "dd if=/dev/zero of=/dev/sda bs=1M",
        "dd of=/dev/rdisk3 if=image.iso",
        "sudo dd if=/dev/urandom of=\"/dev/nvme0n1\"",
        "D=/dev/sda; dd if=/dev/zero of=$D",
        "cat /dev/zero > /dev/sda",
        "echo x | sudo tee /dev/sdb",
        "cp image.iso /dev/disk4",
        "shred /dev/sda",
        "wipefs -a /dev/sda",
        "blkdiscard /dev/nvme0n1",
        "sgdisk --zap-all /dev/sda",
        "sgdisk -Z /dev/sda",
        "echo ',,L' | sfdisk /dev/sda",
        "parted -s /dev/sda mklabel gpt",
        "cryptsetup luksFormat /dev/sda2",
        "diskutil eraseDisk APFS Empty disk2",
        "diskutil apfs deleteContainer disk1",
        "zpool destroy tank",
        "hdparm --security-erase x /dev/sda",
        "nvme format /dev/nvme0n1",
    ]);
}

#[test]
fn lets_ordinary_work_pass() {
    passed(&[
        "",
        "ls ~",
        "ls -la /",
        "rm -rf target",
        "rm -rf ./target/",
        "rm -rf node_modules dist build",
        "rm -rf target/*",
        "rm -rf \"$PWD/target\"",
        "rm -rf ./*.log",
        "rm *.o",
        "rm -rf ~/code/repo/dist",
        "rm -rf ~/.cache/pirc",
        "rm -rf ~/Downloads/old*",
        "rm -rf /tmp/build-1",
        "rm -rf /tmp/*",
        "rm -rf /var/log/app",
        "rm -rf /usr/local/lib/node_modules/thing",
        "rm -rf /opt/thing",
        "rm -rf /etc/nginx/conf.d/old.conf",
        "rm -rf \"$TMP\"/*",
        "rm -rf $BUILD_DIR/*",
        "rm -rf \"$(mktemp -d)\"",
        "cd build && rm -rf *",
        "cd target/debug; rm -rf ./*",
        "(cd ~ && ls); rm -rf target",
        "cd /tmp/x && rm -rf *",
        "echo 'rm -rf /'",
        "echo \"never run rm -rf ~\" >> NOTES.md",
        "printf '%s\\n' 'rm -rf /' > script.txt",
        "git commit -m 'stop rm -rf / from running'",
        "grep -rn 'rm -rf ~' .",
        "cat > notes.md <<'EOF'\nNever run\nrm -rf ~\nEOF",
        "cat <<EOF | tee clean.txt\nrm -rf /\nEOF",
        "# rm -rf /\nls",
        "ls # it's fine: rm -rf ~",
        "for f in *.tmp; do rm -f \"$f\"; done",
        "for d in a b; do rm -rf \"$d\"; done",
        "find . -name '*.pyc' -delete",
        "find . -name node_modules -prune -exec rm -rf {} +",
        "find ~ -name .DS_Store -delete",
        "find ~/code/repo/target -delete",
        "find . -type d -empty -delete",
        "find . -mtime +7 -delete",
        "find ~ -name '*.log'",
        "find / -name pirc 2>/dev/null",
        "find . -name '*.orig' -print0 | xargs -0 rm",
        "ls *.bak | xargs rm",
        "ls target | grep old | xargs rm -rf",
        "rsync -a --delete dist/ site/",
        "rsync -a ~/ /backup/",
        "mv target /tmp/target-old",
        "mv * sub/",
        "cp -r ~/.config/thing .",
        "dd if=/dev/zero of=disk.img bs=1M count=10",
        "dd if=/dev/sda of=backup.img",
        "mkfs.ext4 disk.img",
        "mkfs.ext4 /dev/loop0",
        "fdisk -l /dev/sda",
        "sfdisk --dump /dev/sda",
        "parted /dev/sda print",
        "wipefs /dev/sda",
        "diskutil list",
        "zpool status",
        "echo done > /dev/null",
        "cat x | tee /dev/stderr",
        "sudo apt-get install ripgrep",
        "docker run --rm -v ~/code:/src alpine ls",
        "git rm -rf old",
        "git clean -fdx",
        "sh build.sh",
        "bash -c 'rm -rf target'",
        "if [ -d target ]; then rm -rf target; fi",
        "rm -rf ../other-repo/dist",
        "rm -rf 'it'\\''s here'",
        "rm -rf '*'",
        "echo $((1 + 2)); rm -rf dist",
        "rm -rf",
        "unterminated 'quote",
    ]);
}

#[test]
fn asks_before_a_whole_workspace_goes() {
    asked(&[
        "rm -rf *",
        "rm -rf ./*",
        "rm -rf .",
        "rm -rf ./",
        "rm -rf * .*",
        "rm -rf ./* ./.[!.]*",
        "rm -rf {*,.*}",
        "rm -rf -- *",
        "rm -fr ./**",
        "rm -rf */",
        "rm -rf $PWD",
        "rm -rf \"$PWD\"/*",
        "rm -rf \"$(pwd)\"",
        "rm -rf `pwd`/*",
        "rm -rf \"$(git rev-parse --show-toplevel)\"",
        "rm -rf ../repo",
        "rm -rf ../re*",
        "rm -rf ../*",
        "rm -rf ~/code",
        "rm -rf ~/code/repo",
        "rm -rf ~/code/repo/*",
        "cd src; cd ..; rm -rf *",
        "cd src && rm -rf ../*",
        "sudo rm -rf *",
        "sh -c 'rm -rf *'",
        "for f in *; do rm -rf \"$f\"; done",
        "find . -delete",
        "find . -mindepth 1 -delete",
        "find . -mindepth 1 -maxdepth 1 -exec rm -rf {} +",
        "find . -type f -delete",
        "find -delete",
        "ls -A | xargs rm -rf",
        "ls | xargs -I{} rm -rf {}",
        "rsync -a --delete /tmp/empty/ ./",
        "echo ok && rm -rf ./*",
        "echo $(date); rm -rf *",
    ]);
}

#[test]
fn what_everything_covers_is_refused_also_when_the_agent_may_write_it() {
    // `allowedPaths: ["~"]`, and a command that names both.
    let roots = [workspace(), HOME.to_owned()];
    for command in ["rm -rf ~", "rm -rf ~/*", "rm -rf * ~", "cd ~ && rm -rf *"] {
        assert!(
            matches!(
                check(command, &workspace(), &roots, HOME),
                Some(Erases::Everything(_))
            ),
            "{command:?}"
        );
    }
    assert_eq!(
        check("rm -rf ~/code/repo/*", &workspace(), &roots, HOME),
        Some(Erases::Workspace(workspace()))
    );
    assert_eq!(check("rm -rf ~/x", &workspace(), &roots, HOME), None);
}

#[test]
fn follows_links_as_the_program_does() {
    let dir = tempfile::tempdir().unwrap();
    let base = real_resolve(&dir.path().display().to_string());
    let home = format!("{base}/home");
    let workspace = format!("{base}/work/repo");
    std::fs::create_dir_all(format!("{home}/docs")).unwrap();
    std::fs::create_dir_all(format!("{workspace}/src")).unwrap();
    std::os::unix::fs::symlink(&home, format!("{workspace}/to-home")).unwrap();
    std::os::unix::fs::symlink(format!("{home}/docs"), format!("{workspace}/docs")).unwrap();
    let found = |command: &str| check(command, &workspace, std::slice::from_ref(&workspace), &home);
    // The link alone goes.
    assert_eq!(found("rm -rf to-home"), None);
    for command in [
        "rm -rf to-home/",
        "rm -rf to-home/*",
        "rm -rf docs/..",
        "find to-home/ -delete",
        "cd to-home && rm -rf *",
        "cd -P docs; rm -rf ../*",
    ] {
        assert!(
            matches!(found(command), Some(Erases::Everything(_))),
            "{command:?}: {:?}",
            found(command)
        );
    }
    // `cd` goes back by name, so this is the workspace.
    assert_eq!(
        found("cd docs; cd ..; rm -rf *"),
        Some(Erases::Workspace(workspace.clone()))
    );
}

#[test]
fn says_what_would_go() {
    assert_eq!(
        found("rm -rf ~"),
        Some(Erases::Everything(format!("the home folder {HOME}")))
    );
    assert_eq!(
        found("rm -rf /"),
        Some(Erases::Everything("the whole system (/)".to_owned()))
    );
    assert_eq!(
        found("dd if=/dev/zero of=/dev/sda"),
        Some(Erases::Everything("the disk /dev/sda".to_owned()))
    );
}

#[test]
fn a_deep_or_odd_command_ends() {
    let mut nested = "rm -rf target".to_owned();
    for _ in 0..40 {
        nested = format!("echo $({nested})");
    }
    assert_eq!(found(&nested), None);
    assert_eq!(found(&"{a,b}".repeat(40)), None);
    assert_eq!(found(&format!("rm {}", "{a,b}".repeat(40))), None);
    for command in ["$(", "`", "<<", "<<<", "((", "))", "rm ${", "rm {a,", "\\"] {
        let _ = found(command);
    }
}
