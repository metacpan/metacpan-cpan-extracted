package main;
use 5.020;
use strict;
use warnings;
use autodie;
use Archive::Tar;
use Config;
use CPAN::Meta;
use CPAN::Meta::Validator;
use Cwd            qw(getcwd);
use English        qw(-no_match_vars);
use File::Basename qw(dirname);
use File::Copy     qw(copy);
use File::Path     qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($RealBin);
use Test2::V0;
use Math::RiceMath::HtHx ();

plan skip_all => 'repository checkout required'
    if !-e File::Spec->catfile( $RealBin, '..', '..', '.git' );

my $make       = $Config{make} || 'make';
my @candidates = map { File::Spec->catfile( $_, $make ) } File::Spec->path;
plan skip_all => 'make is not installed' if !grep { -x $_ && !-d $_ } @candidates;

# Given the dist, when built outside the checkout, then checks and tarball succeed.
my $dist = File::Spec->rel2abs( File::Spec->catdir( $RealBin, '..' ) );
open my $manifest_file, '<', File::Spec->catfile( $dist, 'MANIFEST' );
my @manifest = <$manifest_file>;
close $manifest_file;
chomp @manifest;
for my $required (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
    ok( scalar( grep { $_ eq $required } @manifest ), "MANIFEST includes $required" );
}
my $temporary = tempdir( CLEANUP => 1, TMPDIR => 1 );
for my $file (@manifest) {
    my $destination = File::Spec->catfile( $temporary, $file );
    make_path( dirname($destination) );
    copy( File::Spec->catfile( $dist, $file ), $destination );
}
my $original = getcwd();
chdir $temporary;

sub run_commands {
    my @commands = @_;
    for my $command (@commands) {
        open my $process, '-|', @{$command};
        while ( my $line = <$process> ) { note $line; }
        close $process;
        is( $CHILD_ERROR, 0, join q{ }, @{$command} );
    }
    return;
}
run_commands( [ $EXECUTABLE_NAME, 'Makefile.PL' ], [ $make, 'distcheck' ], [ $make, 'dist' ] );
my $name = 'Math-RiceMath-HtHx-' . $Math::RiceMath::HtHx::VERSION;
is( $name, 'Math-RiceMath-HtHx-v0.1.2', 'strict release archive name' );
my $tar = Archive::Tar->new( "$name.tar.gz", 1 );
ok( $tar, 'distribution tarball is readable' );
if ($tar) {
    my @files = sort map {s{\A\Q$name\E/}{}rx} grep { !m{/\z}x } $tar->list_files;

    # MakeMaker adds metadata to the archive; every source file must survive.
    for my $file (@manifest) {
        ok( scalar( grep { $_ eq $file } @files ), "tarball includes $file" );
    }
}
my $meta     = CPAN::Meta->load_json_string( $tar->get_content("$name/META.json") );
my $metadata = $meta->as_struct;
is( $metadata->{'meta-spec'}{version}, 2,                                     'meta-spec 2' );
is( $metadata->{author},               ['Kevin J. Rice <info@ricemath.com>'], 'author' );
my %licenses = map { $_ => 1 } @{ $metadata->{license} };
is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'dual license' );
my $validator = CPAN::Meta::Validator->new($metadata);
ok( $validator->is_valid, 'metadata validates against meta-spec 2' );
my $resources = $metadata->{resources};
is( $resources->{homepage},
    'https://github.com/ricemath/ricemath-ht-hx/blob/HEAD/docs/perl.md', 'homepage' );
is( $resources->{repository},
    {   type => 'git',
        url  => 'https://github.com/ricemath/ricemath-ht-hx.git',
        web  => 'https://github.com/ricemath/ricemath-ht-hx',
    },
    'repository'
);
is( $resources->{bugtracker}{web},
    'https://github.com/ricemath/ricemath-ht-hx/issues', 'bugtracker' );

# Given an unpacked archive outside the checkout, when tested, then it passes.
my $unpack = tempdir( CLEANUP => 1, TMPDIR => 1 );
local %ENV = %ENV;
local $ENV{RICEMATH_HT_HX_LIB} = Math::RiceMath::HtHx::find_library();
delete @ENV{ grep {/\ARICEMATH_.*_RESULTS\z/x} keys %ENV };
chdir $unpack;
ok( $tar->extract(), 'archive unpacks into an empty directory' );
chdir $name;
run_commands( [ $EXECUTABLE_NAME, 'Makefile.PL' ], [ $make, 'test' ] );
chdir $original;
done_testing;
1;
