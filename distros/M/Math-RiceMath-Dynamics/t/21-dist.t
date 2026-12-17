package main;

use 5.020;
use strict;
use warnings;

use Test2::V0;
use Carp qw(croak);
use Config;
use Cwd        qw(abs_path getcwd);
use File::Copy qw(copy);
use File::Find qw(find);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use IO::Select;
use IPC::Open3 qw(open3);
use Symbol     qw(gensym);

my $make   = $Config{make} || 'make';
my @search = File::Spec->path;
plan skip_all => 'make is not installed'
    if !grep { -x File::Spec->catfile( $_, $make ) } @search;
my $dist = abs_path("$Bin/..");
plan( skip_all => 'repository checkout required' ) if !-e "$dist/../.git";
my $temp = tempdir( 'ricemath-perl-dist-XXXXXX', TMPDIR => 1, CLEANUP => 1 );

sub files {
    my ($root) = @_;
    my @paths;
    find(
        {   no_chdir => 1,
            wanted   => sub {
                return if !-f $File::Find::name;
                my $name = $File::Find::name;
                $name =~ s{\A\Q$root/\E}{}xms;
                push @paths, $name;
            },
        },
        $root,
    );
    @paths = sort @paths;
    return @paths;
}

sub run_command {
    my (@command) = @_;
    my $error     = gensym;
    my $pid       = open3( my $input, my $output, $error, @command );
    close $input or croak "Cannot close child input: $!";
    my $select = IO::Select->new( $output, $error );
    my $text   = q{};
    while ( my @ready = $select->can_read ) {
        for my $handle (@ready) {
            my $count = sysread $handle, my $buffer, 8192;
            croak "Cannot read child output: $!" if !defined $count;
            if ($count) { $text .= $buffer; }
            else {
                $select->remove($handle);
                close $handle or croak "Cannot close child output: $!";
            }
        }
    }
    waitpid $pid, 0;
    my $status = $?;
    is( $status, 0, join q{ }, @command ) or diag $text;
    return;
}

# Given the dist, when packaging runs outside the tree, then no source file is added.
my @before = files($dist);
for my $name (@before) {
    my ( $volume, $directory ) = File::Spec->splitpath("$temp/$name");
    make_path( File::Spec->catpath( $volume, $directory, q{} ) );
    copy( "$dist/$name", "$temp/$name" ) or croak "Cannot copy $name: $!";
}
ok( -f "$temp/examples/example.pl", 'distribution includes the example' );
my $cwd = getcwd;
chdir $temp or croak "Cannot enter temporary dist: $!";
run_command( $^X,   'Makefile.PL' );
run_command( $make, 'distcheck' );
run_command( $make, 'dist' );
my @tarballs = glob 'Math-RiceMath-Dynamics-*.tar.gz';
is( \@tarballs, ['Math-RiceMath-Dynamics-v0.1.2.tar.gz'], 'make dist produced the v0.1.2 tarball' );
chdir $cwd or croak "Cannot restore working directory: $!";
is( [ files($dist) ], \@before, 'packaging left no files in the source tree' );

done_testing;

1;
