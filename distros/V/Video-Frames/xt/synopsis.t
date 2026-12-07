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

done_testing;
