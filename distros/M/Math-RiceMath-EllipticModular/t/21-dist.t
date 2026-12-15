package main;

use 5.020;
use strict;
use warnings;
use autodie;
use Test2::V0;
use Carp                            qw(croak);
use Config                          qw(%Config);
use Cwd                             qw(abs_path getcwd);
use File::Copy                      qw(copy);
use File::Find                      qw(find);
use File::Path                      qw(make_path);
use File::Spec                      ();
use File::Temp                      qw(tempdir);
use FindBin                         qw($Bin);
use Math::RiceMath::EllipticModular ();

my ($make) = grep { -f $_ && -x _ }
    map { File::Spec->catfile( $_, $Config{make} ) } File::Spec->path;
plan skip_all => 'make is not installed; distribution build unavailable' if !defined $make;

plan skip_all => 'repository checkout required'
    if !-f "$Bin/../Makefile.PL" || !-f "$Bin/../../docs/perl.md";

my $source = abs_path("$Bin/..");
my $temp   = tempdir( CLEANUP => 1, TMPDIR => 1 );
my $dist   = "$temp/perl";

# Given the distribution, when packaged, then all writes occur in an external temporary copy.
find(
    {   no_chdir => 1,
        wanted   => sub {
            my $relative = File::Spec->abs2rel( $File::Find::name, $source );
            my $target   = File::Spec->catfile( $dist, $relative );
            if ( -d $File::Find::name ) {
                make_path($target);
            }
            elsif ( -f $File::Find::name ) {
                copy( $File::Find::name, $target ) or croak "copy failed: $!";
            }
            return;
        },
    },
    $source,
);

sub run_command {
    my (@command) = @_;
    pipe my $output, my $writer;
    my $child = fork;
    croak "fork failed: $!" if !defined $child;
    if ( !$child ) {
        close $output;
        open STDOUT, '>&', $writer;
        open STDERR, '>&', $writer;
        close $writer;
        exec { $command[0] } @command or croak "exec failed: $!";
    }
    close $writer;
    my @output = <$output>;
    close $output;
    waitpid $child, 0;
    my $status = $?;
    is $status, 0, "@command exits successfully";
    diag @output if $status;
    return join q{}, @output;
}

my $original = getcwd;
chdir $dist;
run_command( $^X, 'Makefile.PL' );
my $check = run_command( $make, 'distcheck' );
unlike $check, qr/(?:Not[ ]in[ ]MANIFEST|No[ ]such[ ]file)/x, 'distcheck has no missing files';
run_command( $make, 'dist' );
my $archive
    = 'Math-RiceMath-EllipticModular-' . $Math::RiceMath::EllipticModular::VERSION . '.tar.gz';
ok -s $archive, 'distribution tarball exists and is nonempty';
chdir $original;

done_testing;

1;
