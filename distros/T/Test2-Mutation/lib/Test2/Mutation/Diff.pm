package Test2::Mutation::Diff;
use v5.38;

use Exporter qw(import);

our @EXPORT_OK = qw(read_diff);

# The files of a unified diff, with the lines that it adds or changes:
# { paths => [what the file may be called, the first one that exists], lines => { number => content } }.
# What is not understood is an error, as it would look like a change without mutants.
sub read_diff ($diff) {
    die "not a unified diff\n" if $diff =~ /\S/ && $diff !~ /^(?:diff --git |\+\+\+ )/m;
    # "file" is set between its "+++" and the next file, where each other line with a "+" belongs to a hunk. "number" is
    # the one of the next new line, and the others are how many lines of the hunk are left.
    my %at = (files => [], file => undef, old_path => undef, number => undef, old_left => 0, new_left => 0);
    for my $line (split /\n/, $diff =~ s/\n\z//r, -1) {
        $at{old_left} || $at{new_left} ? _read_hunk(\%at, $line) : _read_head(\%at, $line);
    }
    die "the diff ends in the middle of a hunk\n" if $at{old_left} || $at{new_left};
    die "the diff has a file without a hunk\n" if grep { !delete $_->{has_hunk} } $at{files}->@*;
    return [ grep { $_->{lines}->%* } $at{files}->@* ];
}

# A line of a hunk
sub _read_hunk ($at, $line) {
    $line = ' ' if $line =~ /\A\r?\z/;    # some programs remove the space of an empty line
    my $kind = $line =~ s/\A([-+\\ ])// ? $1 : die "not a unified diff: $line\n";
    return if $kind eq '\\';    # No newline at end of file
    $at->{file}{lines}{ $at->{number} } = $line if $kind eq '+';
    $at->{old_left}-- if $kind ne '+';
    if ($kind ne '-') {
        $at->{new_left}--;
        $at->{number}++
    }
    die "the diff has a hunk with too many lines\n" if $at->{old_left} < 0 || $at->{new_left} < 0;
}

# A line before a hunk
sub _read_head ($at, $line) {
    if ($line =~ /\A--- (.*)/) {
        $at->@{ qw(old_path file) } = (_path_of($1), undef);
    } elsif ($line =~ /\A\+\+\+ (.*)/) {
        push $at->{files}->@*, $at->{file} = { paths => [ _candidates($at->{old_path}, _path_of($1)) ], lines => {} };
    } elsif ($at->{file} && $line =~ /\A@@ -[0-9]+(?:,([0-9]+))? \+([0-9]+)(?:,([0-9]+))? @@/ && ($2 || !($3 // 1))) {
        $at->@{ qw(old_left number new_left) } = ($1 // 1, $2, $3 // 1);
        $at->{file}{has_hunk}                  = 1;
    } elsif ($line =~ /\A@@@/) {
        die "the diff of a merge has several old versions, and cannot be used\n";
    } elsif ($line =~ /\A@@/ || $at->{file} && $line =~ /\A\+/) {
        die "not a unified diff: $line\n";
    }
    # After "-- " there may be the message of the next commit
    elsif ($line =~ /\A(?:diff |-- \z)/) {
        $at->@{ qw(old_path file) } = ();
    }
}

# What follows "+++ ". It is undef for a file that is gone.
sub _path_of ($name) {
    $name =~ s/\r\z//;
    if ($name =~ /\A"(.*)"/) {
        state %character = (a => "\a", b => "\b", f => "\f", n => "\n", r => "\r", t => "\t", v => "\x0b");
        $name = $1 =~ s/\\([0-7]{3}|.)/length $1 == 3 ? chr oct $1 : $character{$1} \/\/ $1/ger;
    } else {
        $name =~ s/\t.*//;    # the time of the file
    }
    return $name eq '/dev/null' ? undef : $name;
}

# git writes a/lib/Price.pm and b/lib/Price.pm, or other letters, and "diff -r" two directories. When both are the same,
# there is nothing in front of the path: eg/lib/Price.pm is not lib/Price.pm.
sub _candidates ($old, $new) {
    return if !defined $new;
    my ($first, $rest) = $new =~ m{\A([^/]+)/(.+)}s;
    return $new if !defined $rest || defined $old && $old eq $new;
    my $is_prefix = $first =~ /\A[abciow]\z/ || defined $old && $old =~ m{\A[^/]+/\Q$rest\E\z};
    return $new, $is_prefix ? $rest : ();
}

1;
