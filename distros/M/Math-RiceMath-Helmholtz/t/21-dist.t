package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use Config                qw(%Config);
use Cwd                   qw(getcwd);
use File::Copy            qw(copy);
use File::Find            ();
use File::Path            qw(make_path);
use File::Spec            ();
use File::Temp            qw(tempdir);
use FindBin               ();
use Archive::Tar          ();
use CPAN::Meta            ();
use CPAN::Meta::Validator ();

my $checkout = File::Spec->catdir( $FindBin::Bin, File::Spec->updir, File::Spec->updir );
plan skip_all => 'repository checkout required'
    if !-e File::Spec->catfile( $checkout, '.git' );

my $make = $Config{make} || 'make';
my ($make_path) = grep { -f $_ && -x $_ }
    map { File::Spec->catfile( $_, $make ) } File::Spec->path;
plan skip_all => 'make is not installed' if !$make_path;
my $source = File::Spec->rel2abs( File::Spec->catdir( $FindBin::Bin, File::Spec->updir ) );
my $temp   = tempdir( TMPDIR => 1, CLEANUP => 1 );
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            my $relative = File::Spec->abs2rel( $_, $source );
            my $target   = File::Spec->catfile( $temp, $relative );
            if    ( -d $_ ) { make_path($target); }
            elsif ( -f $_ ) { copy( $_, $target ) or croak "copy $_: $!"; }
            return;
        }
    },
    $source,
);

sub run_in_temp {
    my ( $directory, @command ) = @_;
    my $original = getcwd();
    chdir $directory or croak "chdir $directory: $!";
    my $pid = open my $pipe, '-|';
    croak "cannot run @command: $!" if !defined $pid;
    if ( !$pid ) {
        open STDERR, '>&', STDOUT or croak "redirect stderr: $!";
        exec { $command[0] } @command or croak "exec @command: $!";
    }
    my $output  = do { local $/ = undef; <$pipe> };
    my $success = close $pipe;
    chdir $original                     or croak "chdir $original: $!";
    ok( $success, "@command succeeds" ) or diag $output;
    return $output;
}

# Given a temporary dist copy, when built, then check and archive succeed outside the tree.
run_in_temp( $temp, $^X, 'Makefile.PL' );
my $checked = run_in_temp( $temp, $make_path, 'distcheck' );
unlike( $checked, qr/(?:Not\ in\ MANIFEST|No\ such\ file|not\ found)/ixms, 'distcheck is clean' );
run_in_temp( $temp, $make_path, 'distmeta' );
run_in_temp( $temp, $make_path, 'dist' );
ok( -s File::Spec->catfile( $temp, 'Math-RiceMath-Helmholtz-v0.1.2.tar.gz' ),
    'dist tarball exists' );

# Given the archive metadata, when loaded, then meta-spec 2 and release resources validate.
my $archive
    = Archive::Tar->new( File::Spec->catfile( $temp, 'Math-RiceMath-Helmholtz-v0.1.2.tar.gz' ) );
my $json      = $archive->get_content('Math-RiceMath-Helmholtz-v0.1.2/META.json');
my $meta      = CPAN::Meta->load_json_string($json)->as_struct;
my $validator = CPAN::Meta::Validator->new($meta);
ok( $validator->is_valid, 'metadata validates' ) or diag join q{; }, $validator->errors;
is( $meta->{'meta-spec'}{version}, 2,                                         'meta-spec 2' );
is( $meta->{author},               ['Kevin J. Rice <info@ricemath.com>'],     'author' );
is( { map { $_ => 1 } @{ $meta->{license} } }, { mit => 1, apache_2_0 => 1 }, 'dual license' );
is( $meta->{resources},
    {   homepage   => 'https://github.com/ricemath/ricemath-helmholtz/blob/HEAD/docs/perl.md',
        repository => {
            type => 'git',
            url  => 'https://github.com/ricemath/ricemath-helmholtz.git',
            web  => 'https://github.com/ricemath/ricemath-helmholtz',
        },
        bugtracker => { web => 'https://github.com/ricemath/ricemath-helmholtz/issues' },
    },
    'release resources'
);
is( $meta->{prereqs}{runtime}{requires}{'FFI::Platypus'}, '2.00', 'FFI requirement' );

# Given an unpacked archive outside the checkout, when tested, then it stands alone.
my $unpacked = tempdir( TMPDIR => 1, CLEANUP => 1 );
my $original = getcwd();
chdir $unpacked or croak $!;
$archive->extract;
chdir $original or croak $!;
my $dist = File::Spec->catdir( $unpacked, 'Math-RiceMath-Helmholtz-v0.1.2' );
local %ENV = %ENV;
delete $ENV{RICEMATH_HELMHOLTZ_RESULTS};
run_in_temp( $dist, $^X,        'Makefile.PL' );
run_in_temp( $dist, $make_path, 'test' );
done_testing;
1;
