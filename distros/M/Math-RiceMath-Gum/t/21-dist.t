package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use Config;
use Cwd                qw(getcwd abs_path);
use File::Copy         qw(copy);
use ExtUtils::Manifest qw(manicheck filecheck);
use Archive::Tar;
use File::Find qw(find);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);

plan skip_all => 'repository checkout required'
    if !-f "$Bin/../../docs/perl.md" || !-f "$Bin/../Makefile.PL";

my $make = $Config{make} || 'make';
my @candidates
    = File::Spec->file_name_is_absolute($make)
    ? ($make)
    : map { File::Spec->catfile( $_, $make ) } File::Spec->path;
my ($exe) = grep { -f $_ && -x $_ } @candidates;
plan skip_all => 'make is not installed; cannot check the distribution' if !defined $exe;

# Bound the entire archive check, including all subprocesses, to less than one minute.
local $SIG{ALRM} = sub { croak 'distribution check exceeded 50 seconds' };
alarm 50;
my $source = abs_path("$Bin/..");
my $tmp    = tempdir( 'ricemath-gum-dist-XXXXXX', TMPDIR => 1, CLEANUP => 1 );
find(
    {   no_chdir => 1,
        wanted   => sub {
            my $rel  = File::Spec->abs2rel( $File::Find::name, $source );
            my $dest = File::Spec->catfile( $tmp, $rel );
            if    ( -d $File::Find::name ) { make_path($dest) }
            elsif ( -f $File::Find::name ) {
                copy( $File::Find::name, $dest ) or croak "copy $rel: $!";
            }
            return;
        },
    },
    $source
);
my $cwd = getcwd();
chdir $tmp or croak "chdir temporary directory: $!";
is( [ manicheck() ], [], 'all MANIFEST entries exist in the copy' );
is( [ filecheck() ], [], 'all copied files are listed in MANIFEST' );
for my $command ( [ $^X, 'Makefile.PL' ], [ $exe, 'distcheck' ], [ $exe, 'dist' ] ) {
    open my $run, '-|', @{$command} or croak "@{$command}: $!";
    my $output = do { local $/ = undef; <$run> };
    ok( close($run), "Given a temporary dist copy, when @{$command} runs, then it succeeds" )
        or diag $output;
    unlike(
        $output,
        qr/(?:Not[ ]in[ ]MANIFEST|No[ ]such[ ]file|not[ ]found)/x,
        "@{$command}: no missing distribution files"
    );
}
my @archives = glob 'Math-RiceMath-Gum-*.tar.gz';
is( \@archives,
    ['Math-RiceMath-Gum-v0.1.1.tar.gz'],
    'Given make dist, when complete, then the v0.1.1 tarball exists'
);
ok( @archives && -s $archives[0], 'the distribution tarball is nonempty' );
if (@archives) {
    my $tar   = Archive::Tar->new( $archives[0], 1 );
    my @files = $tar->list_files;
    for my $path (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
        ok( scalar( grep {m{/\Q$path\E$}x} @files ), "tarball contains $path" );
    }
}
chdir $cwd or croak "restore directory: $!";
alarm 0;
done_testing;
1;
