package main;
use 5.020;
use strict;
use warnings;
use Carp                  qw(croak);
use Archive::Tar          ();
use CPAN::Meta            ();
use CPAN::Meta::Validator ();
use Cwd                   qw(getcwd);
use File::Copy            qw(copy);
use File::Find            qw(find);
use File::Path            qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
require Test2::V0;
Test2::V0->import();

plan( skip_all => 'repository checkout required' )
    if !-e File::Spec->catfile( $Bin, '..', '..', '.git' );

my ($make) = grep { -f $_ && -x _ }
    map { File::Spec->catfile( $_, 'make' ) } File::Spec->path();
plan( skip_all => 'make is not installed; distribution checks need make' ) if !defined $make;

# Given the dist, when packaging runs, then all generated files stay in a temporary copy.
my $source = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $temp   = tempdir( 'htconv-perl-XXXXXX', TMPDIR => 1, CLEANUP => 1 );
find(
    {   no_chdir => 1,
        wanted   => sub {
            my $relative = File::Spec->abs2rel( $File::Find::name, $source );
            my $target   = File::Spec->catfile( $temp, $relative );
            if ( -d $File::Find::name ) {
                make_path($target);
            }
            elsif ( -f $File::Find::name ) {
                copy( $File::Find::name, $target ) or croak "Cannot copy $relative: $!";
            }
        },
    },
    $source
);
my $cwd = getcwd();
chdir $temp or croak "Cannot enter $temp: $!";
for my $command (
    [ $^X,   'Makefile.PL' ],
    [ $make, 'distcheck' ],
    [ $make, 'distmeta' ],
    [ $make, 'dist' ]
    )
{
    open my $run, '-|', @{$command} or croak "Cannot run @{$command}: $!";
    my $output = do { local $/ = undef; <$run> };
    ok( close($run), "@{$command} succeeds" ) or diag($output);
    unlike(
        $output,
        qr/(?:Not[ ]in[ ]MANIFEST|No[ ]such[ ]file|not[ ]found)/xms,
        "@{$command} reports no missing files"
    );
}
my $tar = Archive::Tar->new('Math-RiceMath-HtConv-v0.1.2.tar.gz');
my $meta
    = CPAN::Meta->load_json_string( $tar->get_content('Math-RiceMath-HtConv-v0.1.2/META.json') );
my $data      = $meta->as_struct();
my $validator = CPAN::Meta::Validator->new($data);
ok( $validator->is_valid(), 'meta-spec 2 validates' ) or diag( $validator->errors() );
is( $data->{'meta-spec'}{version}, 2, 'metadata specification version' );
is( $data->{author},               ['Kevin J. Rice <info@ricemath.com>'], 'metadata author' );
my %licenses = map { $_ => 1 } @{ $data->{license} };
is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'metadata dual license' );
my $repo = 'https://github.com/ricemath/ricemath-ht-conv';
is( $data->{resources},
    {   homepage   => "$repo/blob/HEAD/docs/perl.md",
        repository => { type => 'git', url => "$repo.git", web => $repo },
        bugtracker => { web  => "$repo/issues" },
    },
    'metadata resources'
);
my @archives = glob 'Math-RiceMath-HtConv-*.tar.gz';
is( \@archives, ['Math-RiceMath-HtConv-v0.1.2.tar.gz'], 'make dist creates the release tarball' );
ok( @archives && -s $archives[0], 'distribution tarball is not empty' );
open my $manifest, '<', 'MANIFEST' or croak "Cannot open MANIFEST: $!";
my $contents = do { local $/ = undef; <$manifest> };
close $manifest or croak "Cannot close MANIFEST: $!";

for my $file (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
    like( $contents, qr/^\Q$file\E$/xms, "distribution includes $file" );
}
chdir $cwd or croak "Cannot restore directory: $!";
done_testing();
1;
