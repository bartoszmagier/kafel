#!/usr/bin/perl
# PreToolUse hook for the team agents: blocks anything that drives the owner's live desktop
# (launching apps, the kafel CLI's window commands, AppleScript, desktop-control MCP tools)
# until the owner approved a manual test session. The /ticket skill writes the approval
# (an epoch deadline) to .claude/state/manual-test-approved-until after asking the owner.
# This catches accidents. It matches command text, so it isn't a security boundary against an agent that works around it.
use strict;
use warnings;
use JSON::PP;
use File::Basename qw(dirname);

my $max_approval_seconds = 2 * 60 * 60;
my $non_desktop_mcp = qr/^mcp__(?:linear|context7|plugin_context7_context7)__/;

my $raw = do { local $/; <STDIN> };
my $event = eval { decode_json($raw) };
block("couldn't read the tool call, so it's blocked to be safe") unless ref $event eq 'HASH';

my $tool = $event->{tool_name} // '';
my $input = $event->{tool_input} // {};
my $command = ref $input eq 'HASH' ? ($input->{command} // '') : '';
my $path = ref $input eq 'HASH' ? ($input->{file_path} // '') : '';

my $project = $ENV{CLAUDE_PROJECT_DIR} // dirname(dirname(dirname(__FILE__)));
my $approval_file = "$project/.claude/state/manual-test-approved-until";

if ($command =~ /manual-test-approved-until/ || $path =~ /manual-test-approved-until/) {
    block("only the main session writes the manual test approval, after asking the owner");
}

exit 0 if approved();

if ($tool =~ /^mcp__/ && $tool !~ $non_desktop_mcp) {
    block("$tool isn't on the hook's list of MCP servers that can't touch the desktop");
}

if ($tool eq 'Bash') {
    my $wrapper = qr/(?:[\w.~\/][^\s"';&|()=]*\/)?(?:sudo|env|nohup|exec|command|time|xargs|bash|sh|zsh|then|do|else)\s+|\w+=\S*\s+|-\S+\s+/;
    # Where a program name can start, including its optional quote and path
    my $start = qr/(?:^|[;&|({`])\s*(?:$wrapper)*["']?(?:[^\s"';&|()]*\/)?/m;
    my %reasons = (
        qr/${start}open\s/                                        => 'opens an app, file or URL on the desktop',
        qr/${start}(?:osascript|cliclick|screencapture)\b/        => 'scripts or captures the desktop',
        qr/${start}(?:killall|pkill)\b/                           => 'quits running apps',
        qr/${start}defaults\s+write\b/                            => "changes an app's settings",
        qr/${start}tccutil\b|${start}reset-accessibility-permission/ => 'resets macOS permissions',
        qr/${start}brew\s+(?:install|reinstall|upgrade|uninstall)\b[^;&|]*kafel/i => 'changes the installed Kafel',
        qr/${start}swift\s+run\b/                                 => 'launches a built binary',
        qr{Kafel\.app/Contents/MacOS/|${start}(?:AeroSpaceApp|run-debug\.sh)(?:["'\s;&|)]|$)}m => 'launches the window manager',
    );
    for my $pattern (keys %reasons) {
        block($reasons{$pattern}) if $command =~ $pattern;
    }
    my $read_only = qr/^(?:list-apps|list-windows|list-workspaces|list-monitors|list-modes|list-exec-env-vars|config)$/;
    while ($command =~ /${start}(?:kafel|aerospace|run-cli\.sh)["']?\s+([a-z][\w-]*)/g) {
        block("`kafel $1` changes the live window layout") unless $1 =~ $read_only;
    }
}

exit 0;

sub approved {
    open(my $fh, '<', $approval_file) or return 0;
    my $deadline = <$fh> // '';
    close $fh;
    $deadline =~ s/\s+//g;
    return $deadline =~ /^\d+$/ && $deadline > time && $deadline <= time + $max_approval_seconds;
}

sub block {
    my ($why) = @_;
    print STDERR "Blocked by the manual test gate: this $why. "
        . "Driving the live desktop is manual testing, and the owner may be using the computer. "
        . "Don't retry or work around it: stop and return a MANUAL TEST REQUEST (steps, what will move on screen, "
        . "how long, side effects such as quitting Kafel or granting Accessibility again). "
        . "The main session asks the owner and resumes you once they approve.\n";
    exit 2;
}
