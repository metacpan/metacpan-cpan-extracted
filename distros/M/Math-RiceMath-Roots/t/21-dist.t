package main;
use strict;
use warnings;
use Carp qw(croak);
use if !$^C, 'Test2::V0';
## no critic (Modules::ProhibitConditionalUseStatements) -- Syntax checks run without optional test dependencies.
use Cwd            qw(abs_path);
use File::Basename qw(dirname);
my $dist = dirname( dirname( abs_path(__FILE__) ) );
my $repo = dirname($dist);
plan( skip_all => 'repository checkout required' ) if !-e "$repo/.git";
chdir $repo or croak $!;
use Config;
use Cwd        qw(getcwd);
use File::Copy qw(copy);
use File::Find qw(find);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use IPC::Open3 qw(open3);
use Symbol     qw(gensym);

my $make = $Config{make} || 'make';
my ($executable) = grep { -f && -x } map { File::Spec->catfile( $_, $make ) } File::Spec->path;
plan( skip_all => 'make is not installed; distribution check needs make' ) if !$executable;
my $source = abs_path('perl');
my $temp   = tempdir( CLEANUP => 1, TMPDIR => 1 );
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            my $relative = File::Spec->abs2rel( $File::Find::name, $source );
            my ( $volume, $directory, undef ) = File::Spec->splitpath($relative);
            make_path(
                File::Spec->catpath( $volume, File::Spec->catdir( $temp, $directory ), q{} ) );
            copy( $File::Find::name, File::Spec->catfile( $temp, $relative ) ) or croak $!;
        },
    },
    $source
);
my $original = getcwd();
chdir $temp or croak $!;
for my $command ( [ $^X, 'Makefile.PL' ], [ $executable, 'distcheck' ], [ $executable, 'dist' ] ) {
    my $output = gensym;
    my $pid    = open3( undef, $output, $output, @{$command} );
    my $text   = do { local $/ = undef; <$output> };
    close $output or croak $!;
    waitpid $pid, 0;
    is( $?, 0, "@{$command} succeeds" ) or diag $text;
    if ( $command->[-1] eq 'distcheck' ) {
        my $unlisted = qr/Not \s in \s MANIFEST/ix;
        my $missing  = qr/No \s such \s file | not \s found/ix;
        unlike(
            $text,
            qr/$unlisted|$missing|missing|extra/ix,
            'distcheck reports no missing or extra files'
        ) or diag $text;
    }
}
ok( -f 'Math-RiceMath-Roots-v0.1.2.tar.gz', 'dist creates the versioned tarball' );
chdir $original or croak $!;
done_testing();
1;
