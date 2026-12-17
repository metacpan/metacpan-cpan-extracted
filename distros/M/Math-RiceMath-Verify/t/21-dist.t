package main;

use 5.020;
use strict;
use warnings;

use Carp                  qw(croak);
use CPAN::Meta            ();
use CPAN::Meta::Validator ();
use Cwd                   qw(getcwd);
use English               qw(-no_match_vars $EXECUTABLE_NAME $CHILD_ERROR $INPUT_RECORD_SEPARATOR);
use File::Basename        qw(dirname);
use File::Find            qw(find);
use File::Path            qw(make_path);
use File::Copy            qw(copy);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
require Test2::V0;
Test2::V0->import;

my $dist = File::Spec->catdir( $Bin, q{..} );
skip_all(q{repository checkout required})
    if !-e File::Spec->catfile( $Bin, q{..}, q{..}, q{.git} );

my $have_make = grep { -x File::Spec->catfile( $_, q{make} ) } File::Spec->path;
skip_all(q{make is not installed}) if !$have_make;

# Given a copy of perl/ outside the tree, when the dist steps run, then each one works.
my $temp = tempdir( CLEANUP => 1, TMPDIR => 1 );
my $copy = File::Spec->catdir( $temp, q{perl} );
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            my $target
                = File::Spec->catfile( $copy, File::Spec->abs2rel( $File::Find::name, $dist ) );
            make_path( dirname($target) );
            copy( $File::Find::name, $target ) or croak "Cannot copy $File::Find::name: $!";
        },
    },
    $dist,
);

sub run_in_copy {
    my (@command) = @_;
    my $here = getcwd();
    chdir $copy or croak "Cannot enter $copy: $!";
    open my $pipe, q{-|}, qq{exec 2>&1; @command} or croak "Cannot start @command: $!";
    my $text = do { local $INPUT_RECORD_SEPARATOR = undef; <$pipe> };
    my $ok   = close $pipe;
    chdir $here or croak "Cannot return to $here: $!";
    return [ $ok, $text // q{} ];
}

my $makefile_pl = run_in_copy( $EXECUTABLE_NAME, q{Makefile.PL} );
ok( $makefile_pl->[0], q{perl Makefile.PL works} ) or diag( $makefile_pl->[1] );
my $distcheck = run_in_copy(q{make distcheck});
ok( $distcheck->[0], q{make distcheck works} ) or diag( $distcheck->[1] );
unlike(
    $distcheck->[1],
    qr/Not[ ]in[ ]MANIFEST|No[ ]such[ ]file/msx,
    q{distcheck finds no difference}
);
my $make_dist = run_in_copy(q{make dist});
ok( $make_dist->[0], q{make dist works} ) or diag( $make_dist->[1] );
my @tarballs = glob File::Spec->catfile( $copy, q{Math-RiceMath-Verify-*.tar.gz} );
is( \@tarballs,
    [ File::Spec->catfile( $copy, q{Math-RiceMath-Verify-v0.1.2.tar.gz} ) ],
    q{make dist made the versioned tarball}
);

# Given generated metadata, when validated, then CPAN meta-spec 2 and release fields agree.
my $distmeta = run_in_copy(q{make distmeta});
ok( $distmeta->[0], q{make distmeta works} ) or diag( $distmeta->[1] );
my $meta = CPAN::Meta->load_file(
    File::Spec->catfile( $copy, q{Math-RiceMath-Verify-v0.1.2}, q{META.json} ) );
my $data      = $meta->as_struct;
my $validator = CPAN::Meta::Validator->new($data);
ok( $validator->is_valid, q{META.json validates} ) or diag( $validator->errors );
is( $data->{'meta-spec'}{version}, 2,                                     q{meta-spec 2} );
is( $data->{author},               ['Kevin J. Rice <info@ricemath.com>'], q{author} );
my %licenses = map { $_ => 1 } @{ $data->{license} };
is( [ sort keys %licenses ], [qw(apache_2_0 mit)], q{dual license} );
my $url = 'https://github.com/ricemath/ricemath-verify';
is( $data->{resources}{homepage}, "$url/blob/HEAD/docs/perl.md", q{homepage} );
is( $data->{resources}{repository},
    { type => 'git', url => "$url.git", web => $url },
    q{repository}
);
is( $data->{resources}{bugtracker}{web},                  "$url/issues", q{bugtracker} );
is( $data->{prereqs}{runtime}{requires}{'FFI::Platypus'}, '2.00',        q{FFI dependency} );
is( $data->{prereqs}{test}{requires}{'Test2::V0'},        0,             q{test dependency} );

done_testing();

1;
