package main;

use strict;
use warnings;
use Carp       qw(croak);
use File::Copy qw(copy);
use File::Find;
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Cwd        qw(getcwd);
use IPC::Open3 qw(open3);
use Test2::V0;
use CPAN::Meta;
use CPAN::Meta::Validator;

sub run_capture {
    my (@cmd) = @_;
    my $out;
    my $pid = eval { open3( undef, $out, undef, @cmd ) } or return q{};
    local $/ = undef;
    my $text = <$out>;
    waitpid $pid, 0;
    return $text // q{};
}

my $in_perl = -d 'perl';
plan( skip_all => 'repository checkout required' ) if !-e ( $in_perl ? '.git' : '../.git' );

my $make = run_capture( 'make', '--version' ) ? 'make' : undef;
skip_all('make is not installed') if !$make;

my $source = File::Spec->rel2abs( $in_perl ? 'perl' : q{.} );
my $temp   = tempdir( CLEANUP => 1 );
my $copy   = "$temp/perl";
make_path($copy);

find(
    {   no_chdir => 1,
        wanted   => sub {
            my $rel = File::Spec->abs2rel( $File::Find::name, $source );
            return if $rel eq q{.};
            if ( -d $File::Find::name ) { make_path("$copy/$rel"); return }
            copy( $File::Find::name, "$copy/$rel" ) or croak "copy $rel: $!";
            return;
        },
    },
    $source,
);

my $start = getcwd();
chdir $copy or croak "chdir: $!";
is( system( $^X,   'Makefile.PL' ), 0, 'perl Makefile.PL works' );
is( system( $make, 'distcheck' ),   0, 'make distcheck works' );
is( system( $make, 'distmeta' ),    0, 'make distmeta works' );
my $meta = CPAN::Meta->load_file('Math-RiceMath-Activity-v0.1.2/META.json');
my $data = $meta->as_struct;
ok( CPAN::Meta::Validator->new($data)->is_valid, 'META.json validates against its specification' );
is( $data->{'meta-spec'}{version}, 2,                                     'meta-spec 2' );
is( $data->{author},               ['Kevin J. Rice <info@ricemath.com>'], 'author' );
my %licenses = map { $_ => 1 } @{ $data->{license} };
is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'dual licence' );
is( $data->{resources},
    {   homepage   => 'https://github.com/ricemath/ricemath-activity/blob/HEAD/docs/perl.md',
        repository => {
            type => 'git',
            url  => 'https://github.com/ricemath/ricemath-activity.git',
            web  => 'https://github.com/ricemath/ricemath-activity'
        },
        bugtracker => { web => 'https://github.com/ricemath/ricemath-activity/issues' },
    },
    'CPAN resource metadata'
);
is( system( $make, 'dist' ), 0, 'make dist works' );
my @tarballs = glob '*.tar.gz';
is( \@tarballs, ['Math-RiceMath-Activity-v0.1.2.tar.gz'], 'make dist wrote the v0.1.2 tarball' );
chdir $start or croak "chdir: $!";

done_testing;

1;
