#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Cwd ();
use File::Find ();
use File::Temp ();

# Every SYNOPSIS runs as it is written, in a directory of its own.

my @modules;
File::Find::find({ wanted => sub { push @modules, $File::Find::name if /\.pm\z/ }, no_chdir => 1 }, 'lib');
plan skip_all => 'run from the dist\'s own directory' unless @modules;

my $back = Cwd::getcwd();
my @inc = map { Cwd::abs_path($_) // $_ } grep { !ref } @INC;
for my $module (sort @modules) {
    open my $in, '<', $module or die "cannot read $module: $!";
    my $text = do { local $/; <$in> };
    close $in;
    my ($synopsis) = $text =~ /^=head1 SYNOPSIS\n(.*?)^=head1 /ms;
    ok(defined $synopsis, "$module has a SYNOPSIS") or next;
    my $code = join '', grep { /^(?:    |\s*$)/ } split /^/, $synopsis;
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    open my $out, '>', "$dir/synopsis.pl" or die;
    print {$out} "use strict;\nuse warnings FATAL => 'all';\n$code\n";
    close $out;
    chdir $dir or die;
    my $said = `"$^X" @{[ map { qq{"-I$_"} } @inc ]} synopsis.pl 2>&1 </dev/null`;
    my $status = $?;
    chdir $back or die;
    is($status, 0, 'which runs as it is written') or diag($said);
    unlike($said, qr/\b(?:warning|uninitialized)\b/i, 'with no warning');
}

# The program's example, as its manual gives it: the first line of its
# SYNOPSIS, run in a directory of its own. It writes the whole 1080 video.
SKIP: {
    skip 'the program is not here', 3 unless -f 'bin/kaleidoscope';
    open my $in, '<', 'bin/kaleidoscope' or die "cannot read bin/kaleidoscope: $!";
    my $text = do { local $/; <$in> };
    close $in;
    my ($example) = $text =~ /^=head1 SYNOPSIS\n\n    (kaleidoscope [^\n]+)\n/m;
    ok(defined $example, 'the program\'s manual begins with an example') or skip 'there is no example', 2;
    my ($name, @arguments) = split ' ', $example;
    my $program = Cwd::abs_path('bin/kaleidoscope');
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    chdir $dir or die;
    my $said = `"$^X" @{[ map { qq{"-I$_"} } @inc ]} "$program" @arguments 2>&1 </dev/null`;
    my $status = $?;
    my ($out) = map { $arguments[ $_ + 1 ] } grep { $arguments[$_] eq '--out' } 0 .. $#arguments - 1;
    my $size = -s ($out // 'kaleidoscope.mp4');
    chdir $back or die;
    is($status, 0, "which runs as it is written: $example") or diag($said);
    like($said, qr/\Q$out\E: 300 frames, $size bytes\n\z/, 'and writes the video it names, 300 frames of it');
}

done_testing;
