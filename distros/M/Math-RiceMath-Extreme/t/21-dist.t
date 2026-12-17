package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use Cwd qw(getcwd);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use Archive::Tar;
use ExtUtils::Manifest qw(maniread manicopy);
use CPAN::Meta;
use CPAN::Meta::Validator;

if ( !-e "$Bin/../../.git" ) {
    plan skip_all => q{repository checkout required};
}

my ($make) = grep { -x $_ } map { File::Spec->catfile( $_, q{make} ) } File::Spec->path;
if ( !$make ) {
    skip_all q{make is not installed};
}

# Run a command in the current directory; return its exit status and its output.
sub run {
    my @command = @_;
    open my $pipe, q{-|}, @command or croak "run: $!";
    local $/ = undef;
    my $text = <$pipe>;
    close $pipe;
    return ( $? >> 8, $text // q{} );
}

# Given a copy of perl/ outside the tree, when the dist steps run, then each one works.
my $source = File::Spec->catdir( $Bin, File::Spec->updir );
my $temp   = tempdir( CLEANUP => 1 );
my $copy   = File::Spec->catdir( $temp, q{perl} );
my $here   = getcwd();
chdir $source or croak "chdir: $!";
manicopy( maniread(), $copy, q{cp} );
chdir $copy or croak "chdir: $!";
my ( $status, $output ) = run( $^X, q{Makefile.PL} );
is( $status, 0, 'perl Makefile.PL works' ) or diag $output;
( $status, $output ) = run( $make, q{distcheck} );
is( $status, 0, 'make distcheck works' ) or diag $output;
unlike( $output, qr/Not\ in\ MANIFEST|No\ such\ file/xms, 'distcheck reports no MANIFEST gap' );

# Given distribution metadata, when validated, then spec 2 and all release fields agree.
( $status, $output ) = run( $make, q{distmeta} );
is( $status, 0, 'make distmeta works' ) or diag $output;
my $meta      = CPAN::Meta->load_file(q{Math-RiceMath-Extreme-v0.1.2/META.json});
my $data      = $meta->as_struct;
my $validator = CPAN::Meta::Validator->new($data);
ok( $validator->is_valid, 'metadata validates' ) or diag [ $validator->errors ];
is( $data->{'meta-spec'}{version}, 2,                                     'meta-spec 2' );
is( $data->{author},               ['Kevin J. Rice <info@ricemath.com>'], 'author' );
my %licenses = map { $_ => 1 } @{ $data->{license} };
is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'dual license' );
my $web = q{https://github.com/ricemath/ricemath-extreme};
is( $data->{resources}{homepage}, "$web/blob/HEAD/docs/perl.md", 'homepage' );
is( $data->{resources}{repository},
    { type => q{git}, url => "$web.git", web => $web }, 'repository' );
is( $data->{resources}{bugtracker}{web}, "$web/issues", 'bugtracker' );
( $status, $output ) = run( $make, q{dist} );
is( $status, 0, 'make dist works' ) or diag $output;
my @tarballs = glob q{Math-RiceMath-Extreme-*.tar.gz};
is( \@tarballs, [q{Math-RiceMath-Extreme-v0.1.2.tar.gz}], 'release tarball name' );

# Given the release tarball, when tested outside the checkout, then its tests pass.
chdir tempdir( CLEANUP => 1 ) or croak "chdir: $!";
ok( Archive::Tar->extract_archive( File::Spec->catfile( $copy, $tarballs[0] ) ), 'unpack tarball' );
chdir q{Math-RiceMath-Extreme-v0.1.2} or croak "chdir: $!";
local $ENV{RICEMATH_EXTREME_RESULTS} = undef;
delete $ENV{RICEMATH_EXTREME_RESULTS};
for my $command ( [ $^X, q{Makefile.PL} ], [ $make, q{test} ] ) {
    ( $status, $output ) = run( @{$command} );
    is( $status, 0, "standalone @{$command}" ) or diag $output;
}
chdir $here or croak "chdir: $!";

done_testing;

1;
