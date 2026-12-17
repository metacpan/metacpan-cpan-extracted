package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use Cwd                   qw(getcwd);
use File::Copy            qw(copy);
use File::Find            ();
use File::Path            qw(make_path);
use File::Spec            ();
use File::Temp            qw(tempdir);
use FindBin               ();
use CPAN::Meta::Validator ();
use Archive::Tar          ();
use JSON::PP              qw(decode_json);

plan skip_all => 'repository checkout required'
    if !-e "$FindBin::Bin/../../.git";
my ($make) = grep { -f $_ && -x _ }
    map { File::Spec->catfile( $_, 'make' ) } File::Spec->path;
plan skip_all => 'make is not installed; distribution checks need make' if !$make;

# Given the dist, when packaged outside the checkout, then no build files stay in it.
my $root = File::Spec->rel2abs("$FindBin::Bin/..");
my $temp = tempdir( 'fluidfittings-dist-XXXXXX', TMPDIR => 1, CLEANUP => 1 );
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            my $relative = File::Spec->abs2rel( $_, $root );
            my $target   = File::Spec->catfile( $temp, $relative );
            if ( -d $_ ) { make_path($target); return }
            copy( $_, $target ) or croak "copy $relative: $!";
        },
    },
    $root,
);
my $before = getcwd();
chdir $temp or croak "chdir temporary dist: $!";
{
    local $SIG{ALRM} = sub { croak 'distribution checks exceeded 50 seconds' };
    alarm 50;
    for my $command ( [ $^X, 'Makefile.PL' ], [ $make, 'distcheck' ], [ $make, 'dist' ] ) {
        open my $pipe, '-|', @{$command} or croak "run $command->[0]: $!";
        my $output  = do { local $/ = undef; <$pipe> };
        my $success = close $pipe;
        ok( $success, join q{ }, @{$command} ) or diag $output;
        unlike(
            $output,
            qr/(?:Not\s+in\s+MANIFEST|No\s+such\s+file)/xms,
            'distribution command reports no missing or unlisted files'
        );
    }
    alarm 0;
}

# Given a built distribution, when metadata is validated, then CPAN v2 fields are complete.
my @archives = glob 'Math-RiceMath-FluidFittings-v0.1.2.tar.gz';
is( scalar @archives, 1, 'make dist creates one tarball' );
ok( @archives && -s $archives[0], 'distribution tarball is nonempty' );
my $archive  = Archive::Tar->new( $archives[0], 1 );
my $metadata = decode_json( $archive->get_content('Math-RiceMath-FluidFittings-v0.1.2/META.json') );
my $validator = CPAN::Meta::Validator->new($metadata);
ok( $validator->is_valid, 'META.json validates against the CPAN metadata specification' )
    or diag [ $validator->errors ];
is( $metadata->{'meta-spec'}{version}, 2, 'metadata uses specification version 2' );
is( $metadata->{author}, ['Kevin J. Rice <info@ricemath.com>'], 'metadata names the author' );
my %licenses = map { $_ => 1 } @{ $metadata->{license} };
is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'metadata includes both licenses' );
my $project = 'https://github.com/ricemath/ricemath-fluid-fittings';
is( $metadata->{resources},
    {   homepage   => "$project/blob/HEAD/docs/perl.md",
        repository => { type => 'git', url => "$project.git", web => $project },
        bugtracker => { web  => "$project/issues" },
    },
    'metadata provides homepage, repository and issue tracker'
);

for my $path ( 'examples/example.pl', 't/20-docs.t', 't/21-dist.t' ) {
    open my $fh, '<', 'MANIFEST' or croak "MANIFEST: $!";
    my $manifest = do { local $/ = undef; <$fh> };
    close $fh or croak "MANIFEST: $!";
    like( $manifest, qr/^\Q$path\E$/xms, "$path is shipped" );
}
chdir $before or croak "restore directory: $!";
done_testing;
1;
