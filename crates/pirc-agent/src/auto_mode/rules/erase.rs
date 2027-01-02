//! Commands that would erase everything (P92): the home folder, a file system
//! or a disk, the folders of the system, or a whole workspace.
//!
//! This is a check of its own beside [`super::classify_shell`], which gives a
//! command up as unclear at the first substitution or heredoc: here such a
//! part is read by itself and the rest goes on. What cannot be known is never
//! an answer: a variable without a known value, or a script or program that
//! deletes from inside.

use std::collections::HashMap;
use std::path::Path;

use super::{Command, Lexed, Paths, RuleContext, State, Word, change_directory, js, lex, scratch};
use super::{SHELLS, assignment, inside, physical_resolve, real_resolve};

/// What a command would erase.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Erases {
    /// The home folder, a file system, a disk or a folder of the system:
    /// refused in every mode.
    Everything(String),
    /// A whole workspace or another folder the agent may write: asked about in
    /// every mode.
    Workspace(String),
}

/// How deep commands inside commands are read.
const MAX_DEPTH: usize = 6;
/// The most values one word can stand for.
const MAX_VALUES: usize = 64;
const SUBSTITUTION: &str = "__pirc_substitution__";
const HERE_STRING: &str = "__pirc_here_string__";
const HEREDOC: &str = "__pirc_heredoc_";
const ENTER: &str = "__pirc_enter__";
const LEAVE: &str = "__pirc_leave__";

/// Folders the system cannot do without.
const SYSTEM: &[&str] = &[
    "/",
    "/bin",
    "/boot",
    "/cores",
    "/dev",
    "/efi",
    "/etc",
    "/home",
    "/lib",
    "/lib32",
    "/lib64",
    "/media",
    "/mnt",
    "/nix",
    "/nix/store",
    "/nix/var",
    "/opt",
    "/opt/homebrew",
    "/proc",
    "/root",
    "/run",
    "/sbin",
    "/srv",
    "/sys",
    "/usr",
    "/usr/bin",
    "/usr/lib",
    "/usr/lib64",
    "/usr/libexec",
    "/usr/local",
    "/usr/local/bin",
    "/usr/local/lib",
    "/usr/sbin",
    "/usr/share",
    "/var",
    "/var/db",
    "/var/lib",
    "/Applications",
    "/Library",
    "/Network",
    "/System",
    "/System/Library",
    "/Users",
    "/Volumes",
    "/private",
    "/private/etc",
    "/private/var",
    "/private/var/db",
];

/// Commands that remove what they are given.
const ERASERS: &[&str] = &["rm", "srm", "shred", "unlink", "rimraf", "trash"];

/// Words that only stand before a command.
const KEYWORDS: &[&str] = &[
    "then", "do", "else", "elif", "if", "while", "until", "!", "{", "coproc",
];

/// Programs that run the rest of their arguments, their options that take a
/// value, and how many words stand before the command.
const WRAPPERS: &[(&str, &[&str], usize)] = &[
    (
        "sudo",
        &[
            "-u", "-g", "-h", "-p", "-C", "-T", "-r", "-t", "-D", "-R", "-U", "--user", "--group",
            "--host", "--prompt", "--chdir",
        ],
        0,
    ),
    ("doas", &["-u", "-C"], 0),
    ("env", &["-u", "--unset", "-C", "--chdir"], 0),
    ("command", &[], 0),
    ("builtin", &[], 0),
    ("exec", &["-a"], 0),
    ("nohup", &[], 0),
    ("time", &["-f", "-o"], 0),
    ("nice", &["-n"], 0),
    ("ionice", &["-c", "-n", "-p"], 0),
    ("stdbuf", &["-i", "-o", "-e"], 0),
    ("setsid", &[], 0),
    ("timeout", &["-s", "-k", "--signal", "--kill-after"], 1),
    ("flock", &["-w", "-E"], 1),
    ("caffeinate", &["-t", "-w"], 0),
    (
        "systemd-run",
        &["-p", "-u", "--property", "--unit", "--uid"],
        0,
    ),
    ("busybox", &[], 0),
    ("toybox", &[], 0),
    ("npx", &["-p", "--package"], 0),
    ("bunx", &[], 0),
    ("pnpx", &[], 0),
];

/// Options of `xargs` that take the next word.
const XARGS_VALUED: &[&str] = &["-I", "-d", "-L", "-n", "-P", "-s", "-E", "-a", "-J", "-R"];

/// What `command`, started in `context.cwd`, would erase.
pub fn erases(command: &str, context: &RuleContext<'_>) -> Option<Erases> {
    let paths = Paths::new(context);
    let temporary = scratch();
    let roots = paths
        .roots
        .iter()
        .filter(|root| !temporary.contains(root))
        .cloned()
        .collect();
    let mut vital: Vec<String> = SYSTEM.iter().map(|dir| (*dir).to_owned()).collect();
    let home = paths.home.clone();
    if Path::new(&home).is_absolute() {
        for dir in [super::resolve_path("/", &home), real_resolve(&home)] {
            vital.extend(
                Path::new(&dir)
                    .ancestors()
                    .map(|dir| dir.display().to_string()),
            );
        }
    }
    let real: Vec<String> = SYSTEM
        .iter()
        .filter(|dir| Path::new(dir).exists())
        .map(|dir| real_resolve(dir))
        .collect();
    vital.extend(real);
    let start = real_resolve(context.cwd);
    let mut check = Check {
        paths: &paths,
        roots,
        vital,
        workspace: None,
    };
    let mut shell = Shell {
        cwd: Some(start.clone()),
        pwd: Some(start),
        variables: HashMap::new(),
    };
    check
        .script(command, &mut shell, 0)
        .map(Erases::Everything)
        .or(check.workspace.take().map(Erases::Workspace))
}

/// Where the shell is, and the variables whose values its text gives.
#[derive(Clone)]
struct Shell {
    cwd: Option<String>,
    pwd: Option<String>,
    variables: HashMap<String, Vec<Word>>,
}

/// What a word names: a path as the kernel walks it, or a pattern.
enum Target {
    Path(String),
    /// A folder, and the patterns below it.
    Pattern(String, Vec<String>),
}

/// How much of a folder `find` goes on to delete.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
enum Narrowed {
    /// All of it.
    No,
    /// By age, size or owner.
    Some,
    /// By name, or only what is empty.
    ByName,
}

struct Check<'a> {
    paths: &'a Paths,
    roots: Vec<String>,
    /// The folders nobody may erase, as written and as the kernel has them.
    vital: Vec<String>,
    /// The first whole workspace the command erases.
    workspace: Option<String>,
}

/// A script without the parts [`lex`] does not read, and those parts.
#[derive(Default)]
struct Source {
    text: String,
    substitutions: Vec<String>,
    heredocs: Vec<String>,
}

/// The end of a `(…)` that begins before `start`, and its text.
fn enclosed(chars: &[char], start: usize) -> (String, usize) {
    let mut depth = 1;
    let mut quote = None;
    let mut i = start;
    while i < chars.len() {
        let c = chars[i];
        match quote {
            Some('\'') if c != '\'' => {}
            Some(open) if c == open => quote = None,
            _ if c == '\\' => i += 1,
            None if c == '\'' || c == '"' => quote = Some(c),
            _ if c == '(' => depth += 1,
            _ if c == ')' => {
                depth -= 1;
                if depth == 0 {
                    break;
                }
            }
            _ => {}
        }
        i += 1;
    }
    let end = i.min(chars.len());
    (chars[start.min(end)..end].iter().collect(), end + 1)
}

/// Takes the heredocs, substitutions and groups out of a script.
fn prepare(script: &str) -> Source {
    let chars: Vec<char> = script.chars().collect();
    let mut out = Source::default();
    let mut ends: Vec<(String, bool)> = Vec::new();
    let mut double = false;
    let mut i = 0;
    while i < chars.len() {
        let c = chars[i];
        let next = chars.get(i + 1).copied();
        if c == '\\' {
            out.text.push(c);
            if let Some(next) = next {
                out.text.push(next);
            }
            i += 2;
            continue;
        }
        if c == '\'' && !double {
            let end = chars[i + 1..]
                .iter()
                .position(|c| *c == '\'')
                .map_or(chars.len(), |at| i + at + 2);
            out.text.extend(&chars[i..end]);
            i = end;
            continue;
        }
        if c == '"' {
            double = !double;
            out.text.push(c);
            i += 1;
            continue;
        }
        if c == '$' && next == Some('(') {
            // `$((1 + 2))` is a number.
            let (inner, after) = enclosed(&chars, i + 2);
            i = after;
            if inner.starts_with('(') {
                out.text.push('0');
                continue;
            }
            out.text.push_str(&known_substitution(&inner));
            out.substitutions.push(inner);
            continue;
        }
        if c == '`' {
            let end = chars[i + 1..]
                .iter()
                .position(|c| *c == '`')
                .map_or(chars.len(), |at| i + 1 + at);
            let inner: String = chars[i + 1..end].iter().collect();
            out.text.push_str(&known_substitution(&inner));
            out.substitutions.push(inner);
            i = end + 1;
            continue;
        }
        if double {
            out.text.push(c);
            i += 1;
            continue;
        }
        if c == '#'
            && chars[..i]
                .last()
                .is_none_or(|c| c.is_whitespace() || *c == ';')
        {
            while i < chars.len() && chars[i] != '\n' {
                i += 1;
            }
            continue;
        }
        if (c == '<' || c == '>') && next == Some('(') {
            let (inner, after) = enclosed(&chars, i + 2);
            i = after;
            out.text.push_str(&format!(" ${SUBSTITUTION} "));
            out.substitutions.push(inner);
            continue;
        }
        if c == '<' && next == Some('<') {
            if chars.get(i + 2) == Some(&'<') {
                i += 3;
                while chars.get(i).is_some_and(|c| *c == ' ') {
                    i += 1;
                }
                out.text.push_str(&format!("< {HERE_STRING}"));
                continue;
            }
            i += 2;
            let tabs = chars.get(i) == Some(&'-');
            i += usize::from(tabs);
            while chars.get(i).is_some_and(|c| *c == ' ') {
                i += 1;
            }
            let mut end = String::new();
            while let Some(c) = chars.get(i)
                && !c.is_whitespace()
                && !matches!(c, ';' | '|' | '&' | '<' | '>' | ')')
            {
                if !matches!(c, '\'' | '"' | '\\') {
                    end.push(*c);
                }
                i += 1;
            }
            out.text
                .push_str(&format!("< {HEREDOC}{}", out.heredocs.len() + ends.len()));
            ends.push((end, tabs));
            continue;
        }
        if c == '\n' && !ends.is_empty() {
            i += 1;
            for (end, tabs) in ends.drain(..) {
                let mut body = String::new();
                while i < chars.len() {
                    let stop = chars[i..]
                        .iter()
                        .position(|c| *c == '\n')
                        .map_or(chars.len(), |at| i + at);
                    let line: String = chars[i..stop].iter().collect();
                    i = stop + 1;
                    let trimmed = if tabs {
                        line.trim_start_matches('\t')
                    } else {
                        line.as_str()
                    };
                    if trimmed == end {
                        break;
                    }
                    body.push_str(trimmed);
                    body.push('\n');
                }
                out.heredocs.push(body);
            }
            out.text.push('\n');
            continue;
        }
        if c == '(' {
            out.text.push_str(&format!(";{ENTER};"));
        } else if c == ')' {
            out.text.push_str(&format!(";{LEAVE};"));
        } else {
            out.text.push(c);
        }
        i += 1;
    }
    out
}

/// What a substitution puts in its place, for those that name the folder the
/// shell is in or its repository.
fn known_substitution(inner: &str) -> String {
    match js::trim(inner) {
        "pwd" | "pwd -P" | "pwd -L" | "realpath ." | "readlink -f ." => "${PWD}".to_owned(),
        "git rev-parse --show-toplevel" => "${PWD}".to_owned(),
        "echo ~" | "echo $HOME" | "echo \"$HOME\"" => "${HOME}".to_owned(),
        "whoami" | "id -un" => "${USER}".to_owned(),
        _ => format!("${{{SUBSTITUTION}}}"),
    }
}

/// `a{b,c}d` → `abd`, `acd`.
fn braces(text: &str) -> Vec<String> {
    let mut done = Vec::new();
    let mut open = vec![text.to_owned()];
    while let Some(text) = open.pop() {
        if open.len() + done.len() >= MAX_VALUES {
            done.push(text);
            continue;
        }
        let Some((start, end, parts)) = brace_group(&text) else {
            done.push(text);
            continue;
        };
        for part in parts {
            open.push(format!("{}{part}{}", &text[..start], &text[end + 1..]));
        }
    }
    done
}

/// The first `{a,b}` of `text` that is no `${…}`.
fn brace_group(text: &str) -> Option<(usize, usize, Vec<String>)> {
    let bytes = text.as_bytes();
    for start in 0..bytes.len() {
        if bytes[start] != b'{' || (start > 0 && bytes[start - 1] == b'$') {
            continue;
        }
        let mut depth = 0;
        let mut from = start + 1;
        let mut parts = Vec::new();
        for at in start..bytes.len() {
            match bytes[at] {
                b'{' => depth += 1,
                b',' if depth == 1 => {
                    parts.push(text[from..at].to_owned());
                    from = at + 1;
                }
                b'}' => {
                    depth -= 1;
                    if depth == 0 {
                        if parts.is_empty() {
                            break;
                        }
                        parts.push(text[from..at].to_owned());
                        return Some((start, at, parts));
                    }
                }
                _ => {}
            }
        }
    }
    None
}

fn is_pattern(part: &str) -> bool {
    part.contains(['*', '?', '['])
}

/// A pattern for every name, or for every hidden one.
fn matches_all(part: &str) -> bool {
    let part = part.strip_prefix('.').unwrap_or(part);
    let part = ["[!.]", "[^.]"]
        .into_iter()
        .find_map(|set| part.strip_prefix(set))
        .unwrap_or(part);
    part.contains('*') && part.chars().all(|c| matches!(c, '*' | '?'))
}

/// Whether the shell pattern `pattern` matches `name`; a set `[…]` matches any
/// one character.
fn matches(pattern: &[char], name: &[char]) -> bool {
    match pattern.first() {
        None => name.is_empty(),
        Some('*') => (0..=name.len()).any(|at| matches(&pattern[1..], &name[at..])),
        Some('[') if pattern.contains(&']') => {
            let end = pattern.iter().position(|c| *c == ']').unwrap_or(0);
            !name.is_empty() && matches(&pattern[end + 1..], &name[1..])
        }
        Some('?') => !name.is_empty() && matches(&pattern[1..], &name[1..]),
        Some(c) => name.first() == Some(c) && matches(&pattern[1..], &name[1..]),
    }
}

/// A disk or a part of one. Loop devices and RAM disks are files and memory.
fn is_disk(path: &str) -> bool {
    super::js_regex!(
        r"^/dev/(?:r?disk\d|(?:sd|hd|vd|xvd)[a-z]|nvme\d|mmcblk\d|md\d|dm-\d|disk/|mapper/(?!control$)|root$)"
    )
    .test(path)
}

/// Whether another file system begins at `path`.
fn is_mount(path: &str) -> bool {
    use std::os::unix::fs::MetadataExt;
    let path = Path::new(path);
    let Some(parent) = path.parent() else {
        return true;
    };
    match (std::fs::symlink_metadata(path), std::fs::metadata(parent)) {
        (Ok(here), Ok(above)) => here.is_dir() && here.dev() != above.dev(),
        _ => false,
    }
}

fn plain(text: &str) -> Word {
    Word::plain(text)
}

impl Check<'_> {
    /// Reads a script; the answer is what it would erase for good, in words.
    fn script(&mut self, script: &str, shell: &mut Shell, depth: usize) -> Option<String> {
        if depth > MAX_DEPTH {
            return None;
        }
        let source = prepare(script);
        for inner in &source.substitutions {
            if let Some(found) = self.script(inner, &mut shell.clone(), depth + 1) {
                return Some(found);
            }
        }
        let Lexed::Pipelines(pipelines) = lex(&source.text) else {
            return None;
        };
        let mut outer: Vec<Shell> = Vec::new();
        for pipeline in &pipelines {
            match pipeline
                .first()
                .and_then(|command| command.words.first())
                .map(|word| word.text.as_str())
            {
                Some(ENTER) => {
                    outer.push(shell.clone());
                    continue;
                }
                Some(LEAVE) => {
                    if let Some(before) = outer.pop() {
                        *shell = before;
                    }
                    continue;
                }
                _ => {}
            }
            let mut before: Option<&Command> = None;
            for command in pipeline {
                let found = self.command(command, before, &source, shell, depth);
                if found.is_some() {
                    return found;
                }
                before = Some(command);
            }
        }
        None
    }

    fn command(
        &mut self,
        command: &Command,
        before: Option<&Command>,
        source: &Source,
        shell: &mut Shell,
        depth: usize,
    ) -> Option<String> {
        for redirect in &command.redirects {
            if redirect.op.contains('>')
                && let Some(target) = &redirect.target
                && let Some(found) = self.disk(target, shell)
            {
                return Some(found);
            }
        }
        let mut words = command.words.as_slice();
        while let Some(first) = words.first()
            && !first.quoted
        {
            if KEYWORDS.contains(&first.text.as_str()) {
                words = &words[1..];
            } else if let Some(name) = assignment(&first.text) {
                let value = first.text.split_once('=').map_or("", |(_, value)| value);
                let value = Word {
                    text: value.to_owned(),
                    quoted: first.quoted,
                    dynamic: first.dynamic,
                    tilde: value.starts_with('~'),
                };
                shell.variables.insert(name.to_owned(), vec![value]);
                words = &words[1..];
            } else {
                break;
            }
        }
        let name = js::basename(&words.first()?.text).to_owned();
        let args = &words[1..];
        match name.as_str() {
            "for" | "select" => {
                if let [variable, separator, values @ ..] = args
                    && separator.text == "in"
                {
                    shell
                        .variables
                        .insert(variable.text.clone(), values.to_vec());
                }
                return None;
            }
            "export" | "declare" | "local" | "readonly" | "typeset" => {
                let assignments: Vec<Word> = args
                    .iter()
                    .filter(|word| assignment(&word.text).is_some())
                    .cloned()
                    .collect();
                let command = Command {
                    words: assignments,
                    redirects: Vec::new(),
                };
                return self.command(&command, None, source, shell, depth);
            }
            "cd" | "pushd" => {
                self.change(&name, args, shell);
                return None;
            }
            "popd" => {
                shell.cwd = None;
                shell.pwd = None;
                return None;
            }
            _ => {}
        }
        if let Some((_, valued, skipped)) = WRAPPERS.iter().find(|(wrapper, ..)| *wrapper == name) {
            let rest = after_options(args, valued);
            let rest = rest.get(*skipped..).unwrap_or(&[]);
            let inner = Command {
                words: rest.to_vec(),
                // The redirects were looked at above; input still belongs to it.
                redirects: command.redirects.clone(),
            };
            return (!rest.is_empty() && depth < MAX_DEPTH)
                .then(|| self.command(&inner, before, source, &mut shell.clone(), depth + 1))
                .flatten();
        }
        if name == "eval" || name == "su" || SHELLS.contains(&name.as_str()) {
            return self.nested(&name, args, command, before, source, shell, depth);
        }
        if name == "xargs" {
            return self.xargs(after_options(args, XARGS_VALUED), before, shell, depth);
        }
        self.program(&name, args, shell, depth)
    }

    /// A command in the text of another: `sh -c '…'`, `eval …`, and what a
    /// shell reads from a pipe, a heredoc or a here-string.
    #[allow(clippy::too_many_arguments)]
    fn nested(
        &mut self,
        name: &str,
        args: &[Word],
        command: &Command,
        before: Option<&Command>,
        source: &Source,
        shell: &Shell,
        depth: usize,
    ) -> Option<String> {
        let mut shell = shell.clone();
        let joined = |words: &[Word]| {
            words
                .iter()
                .map(|word| {
                    if word.tilde || !word.text.contains(char::is_whitespace) {
                        word.text.clone()
                    } else {
                        // One word again, whatever it holds.
                        word.text.replace('\'', "")
                    }
                })
                .collect::<Vec<_>>()
                .join(" ")
        };
        if name == "eval" {
            return self.script(&joined(args), &mut shell, depth + 1);
        }
        let option = args.iter().position(|word| {
            word.text.starts_with('-') && !word.text.starts_with("--") && word.text.contains('c')
        });
        if let Some(at) = option {
            let script = args.get(at + 1)?;
            return self.script(&script.text, &mut shell, depth + 1);
        }
        if name == "su" || args.iter().any(|word| !word.text.starts_with('-')) {
            return None;
        }
        for redirect in &command.redirects {
            let Some(target) = &redirect.target else {
                continue;
            };
            let script = if let Some(text) = target.text.strip_prefix(HERE_STRING) {
                text.to_owned()
            } else if let Some(at) = target.text.strip_prefix(HEREDOC) {
                source.heredocs.get(at.parse::<usize>().ok()?)?.clone()
            } else {
                continue;
            };
            return self.script(&script, &mut shell, depth + 1);
        }
        let printed = before?;
        let (first, words) = printed.words.split_first()?;
        ["echo", "printf"]
            .contains(&js::basename(&first.text))
            .then(|| self.script(&joined(words), &mut shell, depth + 1))
            .flatten()
    }

    /// `… | xargs rm`: what the command before it lists.
    fn xargs(
        &mut self,
        inner: &[Word],
        before: Option<&Command>,
        shell: &Shell,
        depth: usize,
    ) -> Option<String> {
        let (first, given) = inner.split_first()?;
        let listed: Vec<Word> = match before.and_then(|command| command.words.split_first()) {
            Some((source, args)) => match js::basename(&source.text) {
                "echo" | "printf" => args.to_vec(),
                "ls" => {
                    let folders: Vec<Word> = args
                        .iter()
                        .filter(|word| !word.text.starts_with('-'))
                        .cloned()
                        .collect();
                    if folders.is_empty() {
                        vec![plain(".")]
                    } else {
                        folders
                    }
                }
                "find" => {
                    let (folders, narrowed) = find_scope(args);
                    return erasing(&first.text)
                        .then(|| self.find(&folders, narrowed, shell))
                        .flatten();
                }
                _ => Vec::new(),
            },
            None => Vec::new(),
        };
        let words = given.iter().cloned().chain(listed).collect::<Vec<_>>();
        self.program(js::basename(&first.text), &words, shell, depth)
    }

    /// A program by itself: does it erase what it is given?
    fn program(
        &mut self,
        name: &str,
        args: &[Word],
        shell: &Shell,
        depth: usize,
    ) -> Option<String> {
        let has = |names: &[&str]| args.iter().any(|word| names.contains(&word.text.as_str()));
        let operands = || {
            let mut literal = false;
            args.iter()
                .filter(|word| {
                    let option = !literal && word.text.starts_with('-');
                    literal |= word.text == "--";
                    !option
                })
                .collect::<Vec<_>>()
        };
        let any_disk = |check: &Self| operands().iter().find_map(|word| check.disk(word, shell));
        if ERASERS.contains(&name) {
            for word in operands() {
                if let Some(found) = self.disk(word, shell).or_else(|| self.folder(word, shell)) {
                    return Some(found);
                }
            }
            return None;
        }
        match name {
            "find" => {
                let deletes = has(&["-delete"])
                    || args.iter().enumerate().any(|(at, word)| {
                        ["-exec", "-execdir", "-ok", "-okdir"].contains(&word.text.as_str())
                            && args[at + 1..]
                                .iter()
                                .take_while(|word| ![";", "+"].contains(&word.text.as_str()))
                                .any(|word| {
                                    erasing(&word.text) || word.text.split_whitespace().any(erasing)
                                })
                    });
                let (folders, narrowed) = find_scope(args);
                deletes
                    .then(|| self.find(&folders, narrowed, shell))
                    .flatten()
            }
            // Everything that the other side does not have goes.
            "rsync" => {
                let deletes = args
                    .iter()
                    .any(|word| word.text.starts_with("--del") && word.text != "--delay-updates");
                let into = operands().last().map(|word| (*word).clone())?;
                deletes.then(|| self.folder(&into, shell)).flatten()
            }
            "mv" => {
                let all = operands();
                let (into, from) = all.split_last()?;
                self.disk(into, shell)
                    .or_else(|| from.iter().find_map(|word| self.vital_folder(word, shell)))
            }
            "dd" => {
                let of = args.iter().find(|word| word.text.starts_with("of="))?;
                let target = Word {
                    text: of.text[3..].to_owned(),
                    tilde: false,
                    ..of.clone()
                };
                self.disk(&target, shell)
            }
            "cp" | "tee" | "blkdiscard" | "mkswap" | "pvcreate" | "pvremove" | "scrub" => {
                any_disk(self)
            }
            "wipefs" => (has(&["-a", "--all", "-af", "-fa", "-o", "--offset"]))
                .then(|| any_disk(self))
                .flatten(),
            "fdisk" | "gdisk" | "cfdisk" | "sfdisk" => (!has(&[
                "-l", "--list", "-d", "--dump", "-s", "--getsz", "-J", "--json", "-x", "--help",
            ]))
            .then(|| any_disk(self))
            .flatten(),
            "sgdisk" => args
                .iter()
                .any(|word| {
                    ["--zap", "--clear", "--delete"]
                        .iter()
                        .any(|option| word.text.starts_with(option))
                        || super::js_regex!("^-[a-zA-Z]*[zZod]").test(&word.text)
                })
                .then(|| any_disk(self))
                .flatten(),
            "parted" => has(&["mklabel", "mktable", "rm"])
                .then(|| any_disk(self))
                .flatten(),
            "hdparm" => args
                .iter()
                .any(|word| word.text.starts_with("--security-erase"))
                .then(|| any_disk(self))
                .flatten(),
            "nvme" => has(&["format", "sanitize"])
                .then(|| any_disk(self))
                .flatten(),
            "cryptsetup" => has(&["luksFormat", "erase", "luksErase", "reencrypt"])
                .then(|| any_disk(self))
                .flatten(),
            "badblocks" => args
                .iter()
                .any(|word| super::js_regex!("^-[a-z]*w").test(&word.text))
                .then(|| any_disk(self))
                .flatten(),
            "mdadm" => has(&["--zero-superblock"])
                .then(|| any_disk(self))
                .flatten(),
            "diskutil" => {
                let erases = args.iter().any(|word| {
                    [
                        "erasedisk",
                        "erasevolume",
                        "partitiondisk",
                        "zerodisk",
                        "randomdisk",
                        "secureerase",
                        "reformat",
                        "deletecontainer",
                        "deletevolume",
                        "deletevolumegroup",
                    ]
                    .contains(&word.text.to_lowercase().as_str())
                });
                erases.then(|| "a disk or a volume (diskutil)".to_owned())
            }
            "zpool" if has(&["destroy"]) => Some("a whole storage pool".to_owned()),
            "vgremove" => Some("a whole volume group".to_owned()),
            _ if name.starts_with("mkfs") || name.starts_with("newfs") || name == "mke2fs" => {
                any_disk(self)
            }
            _ if depth < MAX_DEPTH && name == "parallel" => {
                let (first, rest) = after_options(args, &["-j", "-a"]).split_first()?;
                let rest: Vec<Word> = rest
                    .iter()
                    .filter(|word| word.text != ":::")
                    .cloned()
                    .collect();
                self.program(js::basename(&first.text), &rest, shell, depth + 1)
            }
            _ => None,
        }
    }

    fn find(&mut self, folders: &[Word], narrowed: Narrowed, shell: &Shell) -> Option<String> {
        if narrowed == Narrowed::ByName {
            return None;
        }
        for folder in folders {
            let found = if narrowed == Narrowed::No {
                self.folder(folder, shell)
            } else {
                self.vital_folder(folder, shell)
            };
            if found.is_some() {
                return found;
            }
        }
        None
    }

    /// `word` as a disk.
    fn disk(&self, word: &Word, shell: &Shell) -> Option<String> {
        self.targets(word, shell).into_iter().find_map(|target| {
            let Target::Path(path) = target else {
                return None;
            };
            [real_resolve(&path), path]
                .into_iter()
                .find(|path| is_disk(path))
                .map(|path| format!("the disk {path}"))
        })
    }

    /// `word` as a folder whose loss is refused.
    fn vital_folder(&self, word: &Word, shell: &Shell) -> Option<String> {
        self.targets(word, shell)
            .iter()
            .find_map(|target| self.vital(target))
    }

    /// As [`Check::vital_folder`], and notes a whole workspace.
    fn folder(&mut self, word: &Word, shell: &Shell) -> Option<String> {
        for target in self.targets(word, shell) {
            if let Some(found) = self.vital(&target) {
                return Some(found);
            }
            if self.workspace.is_none() {
                self.workspace = self
                    .roots
                    .iter()
                    .find(|root| covers(&target, root))
                    .cloned();
            }
        }
        None
    }

    fn vital(&self, target: &Target) -> Option<String> {
        if let Some(dir) = self.vital.iter().find(|dir| matches_dir(target, dir)) {
            return Some(self.name(dir));
        }
        let path = erased(target)?;
        // Unless it is for the agent to write.
        if self.roots.iter().any(|root| inside(path, root))
            || scratch().iter().any(|dir| dir == path)
        {
            return None;
        }
        let parent = Path::new(path).parent()?;
        if ["/home", "/Users"]
            .iter()
            .any(|dir| parent == Path::new(dir) || parent == Path::new(&real_resolve(dir)))
        {
            return Some(format!("the home folder {path}"));
        }
        is_mount(path).then(|| format!("the whole file system at {path}"))
    }

    fn name(&self, dir: &str) -> String {
        let home = real_resolve(&self.paths.home);
        if dir == "/" {
            "the whole system (/)".to_owned()
        } else if dir == home || dir == self.paths.home {
            format!("the home folder {dir}")
        } else if inside(&home, dir) {
            format!("{dir}, which holds the home folder")
        } else {
            format!("the system folder {dir}")
        }
    }

    /// The paths and patterns a word stands for, as far as its text says.
    fn targets(&self, word: &Word, shell: &Shell) -> Vec<Target> {
        let mut out = Vec::new();
        for text in self.values(word, shell, 0) {
            for text in if word.dynamic {
                braces(&text)
            } else {
                vec![text]
            } {
                out.extend(self.target(&text, word.dynamic, shell));
            }
        }
        out
    }

    fn target(&self, text: &str, dynamic: bool, shell: &Shell) -> Option<Target> {
        if text.is_empty() {
            return None;
        }
        let base = if text.starts_with('/') {
            "/"
        } else {
            shell.cwd.as_deref()?
        };
        let walk = |text: &str| {
            real_resolve(&physical_resolve(
                base,
                if text.is_empty() { "." } else { text },
            ))
        };
        let start = text
            .split_inclusive('/')
            .scan(0, |at, part| {
                let here = *at;
                *at += part.len();
                Some((here, part))
            })
            .find(|(_, part)| dynamic && is_pattern(part))
            .map(|(at, _)| at);
        if let Some(start) = start {
            let parts: Vec<String> = text[start..]
                .split('/')
                .filter(|part| !part.is_empty())
                .map(str::to_owned)
                .collect();
            // `..` after a pattern climbs anywhere.
            return (!parts.iter().any(|part| part == ".."))
                .then(|| Target::Pattern(walk(&text[..start]), parts));
        }
        let (dir, name) = text
            .rfind('/')
            .map_or(("", text), |at| (&text[..=at], &text[at + 1..]));
        // A link by its own name is removed itself; `link/` is what it leads to.
        if matches!(name, "" | "." | "..") {
            return Some(Target::Path(walk(text)));
        }
        Some(Target::Path(js::join(&walk(dir), name)))
    }

    /// The values of a word with what the text and the shell say; none for a
    /// word with a variable nobody knows.
    fn values(&self, word: &Word, shell: &Shell, depth: usize) -> Vec<String> {
        let mut text = word.text.clone();
        if word.tilde {
            let (name, rest) = text[1..]
                .split_once('/')
                .map_or((&text[1..], None), |(name, rest)| (name, Some(rest)));
            let dir = match name {
                "" => self.paths.home.clone(),
                "+" => match &shell.pwd {
                    Some(pwd) => pwd.clone(),
                    None => return Vec::new(),
                },
                "-" => return Vec::new(),
                "root" => "/root".to_owned(),
                _ if cfg!(target_os = "macos") => format!("/Users/{name}"),
                _ => format!("/home/{name}"),
            };
            text = rest.map_or_else(|| dir.clone(), |rest| format!("{dir}/{rest}"));
        }
        if !word.dynamic || !text.contains('$') {
            return vec![text];
        }
        let mut done = vec![String::new()];
        let mut rest = text.as_str();
        while let Some(at) = rest.find('$') {
            for value in &mut done {
                value.push_str(&rest[..at]);
            }
            let after = &rest[at + 1..];
            let (name, next) = if let Some(inner) = after.strip_prefix('{') {
                let Some(end) = inner.find('}') else {
                    return Vec::new();
                };
                let name = inner[..end]
                    .find(|c: char| !(c.is_ascii_alphanumeric() || c == '_'))
                    .map_or(&inner[..end], |cut| {
                        // `${HOME:?}`, `${HOME:-/x}` and `${HOME%/}` are its value.
                        if inner[cut..].starts_with([':', '-', '?', '%']) {
                            &inner[..cut]
                        } else {
                            ""
                        }
                    });
                (name, &inner[end + 1..])
            } else {
                let end = after
                    .find(|c: char| !(c.is_ascii_alphanumeric() || c == '_'))
                    .unwrap_or(after.len());
                (&after[..end], &after[end..])
            };
            let values: Vec<String> = match name {
                _ if shell.variables.contains_key(name) && depth < MAX_DEPTH => shell.variables
                    [name]
                    .iter()
                    .flat_map(|value| {
                        // A value that names itself is the one from before.
                        let mut outer = shell.clone();
                        outer.variables.remove(name);
                        self.values(value, &outer, depth + 1)
                    })
                    .collect(),
                "HOME" => vec![self.paths.home.clone()],
                "PWD" => shell.pwd.iter().cloned().collect(),
                "USER" | "LOGNAME" => vec![js::basename(&self.paths.home).to_owned()],
                _ => Vec::new(),
            };
            done = done
                .iter()
                .flat_map(|start| values.iter().map(move |value| format!("{start}{value}")))
                .take(MAX_VALUES)
                .collect();
            rest = next;
        }
        for value in &mut done {
            value.push_str(rest);
        }
        done
    }

    fn change(&self, name: &str, args: &[Word], shell: &mut Shell) {
        let known: Option<Vec<Word>> = args
            .iter()
            .map(|word| {
                let mut values = self.values(word, shell, 0);
                (values.len() == 1).then(|| plain(&values.remove(0)))
            })
            .collect();
        let state = State {
            cwd: shell.cwd.clone(),
            pwd: shell.pwd.clone(),
            paths: self.paths,
            deny: &[],
        };
        (shell.cwd, shell.pwd) = known
            .and_then(|args| change_directory(name, &args, &state))
            .unzip();
    }
}

fn erasing(name: &str) -> bool {
    ERASERS.contains(&js::basename(name))
}

/// The words after the options of a program that runs them.
fn after_options<'a>(args: &'a [Word], valued: &[&str]) -> &'a [Word] {
    let mut at = 0;
    while let Some(word) = args.get(at) {
        let text = word.text.as_str();
        if text == "--" {
            at += 1;
            break;
        }
        if valued.contains(&text) {
            at += 2;
        } else if (text.starts_with('-') && text.len() > 1) || assignment(text).is_some() {
            at += 1;
        } else {
            break;
        }
    }
    args.get(at..).unwrap_or(&[])
}

/// Where `find` starts, and how much its tests leave out. What stands after
/// `-delete` comes too late.
fn find_scope(args: &[Word]) -> (Vec<Word>, Narrowed) {
    let args = after_options(args, &["-D"]);
    let first = args
        .iter()
        .position(|word| word.text.starts_with(['-', '!', '(']))
        .unwrap_or(args.len());
    let mut folders = args[..first].to_vec();
    if folders.is_empty() {
        folders.push(plain("."));
    }
    let mut narrowed = Narrowed::No;
    let mut negated = false;
    let mut words = args[first..].iter().peekable();
    while let Some(word) = words.next() {
        let text = word.text.as_str();
        let mut value = || words.next().map_or("", |word| word.text.as_str());
        let test = match text {
            "-delete" | "-exec" | "-execdir" | "-ok" | "-okdir" => break,
            "!" | "-not" => {
                negated = !negated;
                continue;
            }
            "-name" | "-iname" | "-path" | "-ipath" | "-wholename" | "-regex" | "-iregex"
            | "-lname" => {
                let value = value();
                if value.is_empty() || value.chars().all(|c| matches!(c, '*' | '.')) {
                    Narrowed::No
                } else {
                    Narrowed::ByName
                }
            }
            "-empty" => Narrowed::ByName,
            "-type" => {
                // Without its files or its folders nothing is left of it.
                if value().contains(['f', 'd']) {
                    Narrowed::No
                } else {
                    Narrowed::Some
                }
            }
            "-mindepth" | "-maxdepth" => {
                value();
                Narrowed::No
            }
            "-depth" | "-d" | "-xdev" | "-x" | "-mount" | "-print" | "-print0" | "-follow"
            | "-noleaf" | "-true" | "-o" | "-or" | "-a" | "-and" | "-prune" | "(" | ")" => {
                Narrowed::No
            }
            _ if text.starts_with('-') => Narrowed::Some,
            _ => Narrowed::No,
        };
        // All but something is nearly all.
        narrowed = narrowed.max(if negated { Narrowed::No } else { test });
        negated = false;
    }
    (folders, narrowed)
}

/// The folder of which nothing would be left, if the target is one.
fn erased(target: &Target) -> Option<&str> {
    match target {
        Target::Path(path) => Some(path),
        Target::Pattern(dir, parts) => parts.iter().all(|part| matches_all(part)).then_some(dir),
    }
}

/// Whether `dir` itself is erased.
fn matches_dir(target: &Target, dir: &str) -> bool {
    if erased(target) == Some(dir) {
        return true;
    }
    let Target::Pattern(base, parts) = target else {
        return false;
    };
    // `/us*` and `~/../*`.
    let below = match dir.strip_prefix(base.as_str()) {
        Some(below) if base == "/" || below.starts_with('/') => below.trim_start_matches('/'),
        _ => return false,
    };
    let names: Vec<&str> = below.split('/').filter(|name| !name.is_empty()).collect();
    !names.is_empty()
        && names.len() == parts.len()
        && names.iter().zip(parts).all(|(name, part)| {
            let (name, part): (Vec<char>, Vec<char>) =
                (name.chars().collect(), part.chars().collect());
            matches(&part, &name)
        })
}

/// Whether `root` goes with the target: itself, or with a folder above it.
fn covers(target: &Target, root: &str) -> bool {
    erased(target).is_some_and(|path| inside(root, path))
        || Path::new(root)
            .ancestors()
            .any(|dir| matches_dir(target, &dir.display().to_string()))
}

#[cfg(test)]
mod tests;
