package main;
use 5.020;
use strict;
use warnings;
require Test2::V0;
Test2::V0->import;
use autodie qw(chdir);
use Archive::Tar;
use Carp     qw(croak);
use JSON::PP qw(decode_json);
use CPAN::Meta::Validator;
use ExtUtils::Manifest qw(maniread);
use File::Copy         qw(copy);
use File::Basename     qw(dirname);
use File::Path         qw(make_path);
use File::Spec;
use File::Temp                qw(tempdir);
use FindBin                   qw($Bin);
use Math::RiceMath::PhysStats ();

plan( skip_all => 'repository checkout required' )
    if !-e "$Bin/../../.git";

my ($make) = grep { -f $_ && -x _ } map { File::Spec->catfile( $_, 'make' ) } File::Spec->path;
plan( skip_all => 'make is not installed' ) if !$make;

# Given the dist, when packaged in a temporary copy, then the checkout stays untouched.
my $source   = File::Spec->rel2abs("$Bin/..");
my $manifest = maniread("$source/MANIFEST");
for my $file (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
    ok( exists $manifest->{$file}, "MANIFEST includes $file" );
}
my $temp = tempdir( CLEANUP => 1, TMPDIR => 1 );
for my $file ( sort keys %{$manifest} ) {
    my $dest = File::Spec->catfile( $temp, $file );
    make_path( dirname($dest) );
    copy( "$source/$file", $dest ) or croak "copy $file: $!";
}
chdir $temp;
local $SIG{ALRM} = sub { croak "distribution check exceeded 50 seconds" };
alarm 50;
is( system( $^X,   'Makefile.PL' ), 0, 'perl Makefile.PL succeeds' );
is( system( $make, 'distcheck' ),   0, 'make distcheck succeeds' );
is( system( $make, 'dist' ),        0, 'make dist succeeds' );

my $archive = 'Math-RiceMath-PhysStats-v0.1.2.tar.gz';
ok( -s $archive, 'distribution tarball exists' );
my $tar     = Archive::Tar->new( $archive, 1 );
my @members = $tar->list_files;

# Given generated metadata, when validated, then CPAN meta-spec 2 fields agree.
my $data = decode_json( $tar->get_content('Math-RiceMath-PhysStats-v0.1.2/META.json') );
ok( CPAN::Meta::Validator->new($data)->is_valid, 'metadata validates against its schema' );
is( $data->{'meta-spec'}{version}, 2,                                     'meta-spec version 2' );
is( $data->{author},               ['Kevin J. Rice <info@ricemath.com>'], 'author' );
my %licenses = map { $_ => 1 } @{ $data->{license} };
is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'dual license' );
my $repo = 'https://github.com/ricemath/ricemath-phys-stats';
is( $data->{resources},
    {   homepage   => "$repo/blob/HEAD/docs/perl.md",
        repository => { type => 'git', url => "$repo.git", web => $repo },
        bugtracker => { web  => "$repo/issues" },
    },
    'release resources'
);
is( $data->{prereqs}{runtime}{requires}{'FFI::Platypus'}, '2.00', 'only FFI runtime dependency' );

for my $file ( sort keys %{$manifest} ) {
    ok( scalar( grep {m{/\Q$file\E\z}xms} @members ), "tarball contains $file" );
}
alarm 0;
chdir $source;
done_testing();
1;
