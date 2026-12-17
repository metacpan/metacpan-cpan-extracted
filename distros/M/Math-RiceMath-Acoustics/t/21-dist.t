package main;
use 5.020;
use strict;
use warnings;
use Carp                  qw(croak);
use Archive::Tar          ();
use CPAN::Meta            ();
use CPAN::Meta::Validator ();
use Cwd                   qw(getcwd);
use ExtUtils::Manifest    qw(manicheck filecheck);
use File::Copy            qw(copy);
use File::Find            qw(find);
use File::Path            qw(make_path);
use File::Spec            ();
use File::Temp            qw(tempdir);
use FindBin               qw($Bin);
use Test2::V0;

plan( skip_all => 'repository checkout required' ) if !-e "$Bin/../../.git";

my $make = 'make';
my ($executable) = grep { -f $_ && -x $_ }
    map { File::Spec->catfile( $_, $make ) } File::Spec->path();
plan skip_all => "make is missing ($make)" if !$executable;

# Given the dist, when packaging runs, then every artifact stays in a temporary copy.
my $original  = getcwd();
my $source    = File::Spec->rel2abs("$Bin/..");
my $temporary = tempdir( 'acoustics-perl-dist-XXXXXX', TMPDIR => 1, CLEANUP => 1 );
find(
    {   no_chdir => 1,
        wanted   => sub {
            my $relative    = File::Spec->abs2rel( $File::Find::name, $source );
            my $destination = File::Spec->catfile( $temporary, $relative );
            if ( -d $File::Find::name ) { make_path($destination); return; }
            copy( $File::Find::name, $destination ) or croak "Cannot copy $relative: $!";
        }
    },
    $source
);
chdir $temporary or croak "Cannot enter temporary dist: $!";
{
    local $SIG{ALRM} = sub { croak 'Distribution test exceeded 50 seconds'; };
    alarm 50;
    is( [ manicheck() ], [], 'every MANIFEST entry exists' );
    is( [ filecheck() ], [], 'every distribution file is listed' );
    for my $command ( [ $^X, 'Makefile.PL' ], [ $executable, 'distcheck' ],
        [ $executable, 'dist' ] )
    {
        open my $process, '-|', @{$command} or croak "Cannot run @{$command}: $!";
        my $output = do { local $/ = undef; <$process> };
        ok( close($process), "@{$command} succeeds" );
        unlike(
            $output,
            qr/Not[ ]in[ ]MANIFEST|No[ ]such[ ]file/xms,
            "@{$command} has no manifest omissions"
        );
    }
    alarm 0;
}
my @archives = glob 'Math-RiceMath-Acoustics-v0.1.2.tar.gz';
is( scalar @archives, 1, 'make dist creates one tarball' );
ok( @archives && -s $archives[0], 'distribution tarball is nonempty' );
chdir $original or croak "Cannot restore working directory: $!";

# Given a release archive, when metadata is read, then meta-spec 2 validates.
my $archive   = Archive::Tar->new( "$temporary/$archives[0]", 1 );
my $json      = $archive->get_content('Math-RiceMath-Acoustics-v0.1.2/META.json');
my $metadata  = CPAN::Meta->load_json_string($json)->as_struct;
my $validator = CPAN::Meta::Validator->new($metadata);
ok( $validator->is_valid, 'CPAN metadata validates' );
is( $metadata->{'meta-spec'}{version}, 2, 'meta-spec version 2' );
is( $metadata->{author},               ['Kevin J. Rice <info@ricemath.com>'], 'author' );
my %licenses = map { $_ => 1 } @{ $metadata->{license} };
is( [ sort keys %licenses ], [qw(apache_2_0 mit)],                    'dual license' );
is( $metadata->{prereqs}{runtime}{requires}{'FFI::Platypus'}, '2.00', 'FFI prerequisite' );
is( $metadata->{resources},
    {   homepage   => 'https://github.com/ricemath/ricemath-acoustics/blob/HEAD/docs/perl.md',
        repository => {
            type => 'git',
            url  => 'https://github.com/ricemath/ricemath-acoustics.git',
            web  => 'https://github.com/ricemath/ricemath-acoustics',
        },
        bugtracker => { web => 'https://github.com/ricemath/ricemath-acoustics/issues' },
    },
    'CPAN resources'
);
done_testing;
1;
