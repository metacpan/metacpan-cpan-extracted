package main;

use strict;
use warnings;
use Test2::V0;
use Archive::Tar          ();
use Carp                  qw(croak);
use CPAN::Meta            ();
use CPAN::Meta::Validator ();
use JSON::PP              qw(decode_json);
use version               ();
use Cwd                   qw(getcwd);
use File::Copy            qw(copy);
use File::Path            qw(make_path);
use File::Spec            ();
use File::Temp            ();
use FindBin               ();

sub _copy_dist {
    my ( $root, $dest ) = @_;
    open my $fh, '<', File::Spec->catfile( $root, 'MANIFEST' ) or croak "MANIFEST: $!";
    my @manifest;
    while ( my $line = <$fh> ) {
        chomp $line;
        next if $line eq q{};
        $line =~ s/\s.*//xms;
        push @manifest, $line;
    }
    close $fh or croak "close MANIFEST: $!";

    # Given the dist, when packaged, then the checked example and its tests are shipped.
    for my $required (
        qw(examples/example.pl t/20-docs.t t/21-dist.t Changes LICENSE README.md t/fixtures/values.tsv)
        )
    {
        ok( scalar( grep { $_ eq $required } @manifest ), "MANIFEST includes $required" );
    }
    for my $file (@manifest) {
        my @parts  = split m{/}xms, $file;
        my $target = File::Spec->catfile( $dest, @parts );
        pop @parts;
        make_path( File::Spec->catdir( $dest, @parts ) );
        copy( File::Spec->catfile( $root, $file ), $target ) or croak "copy $file: $!";
    }

    return @manifest;
}

sub _run_commands {
    my @commands = @_;
    for my $command (@commands) {
        open my $pipe, '-|', @{$command} or croak "run @{$command}: $!";
        my $output = do { local $/ = undef; <$pipe> };
        ok( close($pipe), "@{$command} succeeds" ) or diag( $output // q{} );
        unlike(
            $output // q{},
            qr/(?:Not\s+in\s+MANIFEST|No\s+such\s+file)/xms,
            "@{$command} has no manifest omissions"
        );
    }
    return;
}

my $root = File::Spec->rel2abs( File::Spec->catdir( $FindBin::Bin, File::Spec->updir ) );
plan skip_all => 'repository checkout required'
    if !-f File::Spec->catfile( $root, File::Spec->updir, 'docs', 'perl.md' );

my ($make) = grep { -f $_ && -x _ } map { File::Spec->catfile( $_, 'make' ) } File::Spec->path;
plan skip_all => 'make is not installed' if !defined $make;
$make = File::Spec->rel2abs($make);
my $tmp  = File::Temp->newdir( 'sequences-dist-XXXXXX', TMPDIR => 1, CLEANUP => 1 );
my $dest = File::Spec->catdir( "$tmp", 'perl' );
make_path($dest);

my @manifest = _copy_dist( $root, $dest );

# Given a temporary copy outside the checkout, when make runs, then it builds a tarball.
my $cwd = getcwd();
chdir $dest or croak "chdir $dest: $!";
_run_commands(
    [ $^X,   'Makefile.PL' ],
    [ $make, 'distcheck' ],
    [ $make, 'distmeta' ],
    [ $make, 'dist' ]
);
opendir my $dh, $dest or croak "opendir: $!";
my @archives = grep {/[.]tar[.]gz\z/xms} readdir $dh;
closedir $dh or croak "closedir: $!";
is( \@archives, ['Math-RiceMath-Sequences-v0.1.1.tar.gz'], 'strict-version distribution tarball' );

if (@archives) {
    my $tar = Archive::Tar->new;
    ok( $tar->read( $archives[0], 1 ), 'tarball can be read' );
    my %packed;
    for my $name ( $tar->list_files ) {
        $name =~ s{\A[^/]+/}{}xms;
        $packed{$name} = 1;
    }
    is( [ grep { !$packed{$_} } @manifest ], [], 'tarball contains every manifest entry' );

    # Given generated metadata, when validated, then meta-spec 2 and release resources agree.
    my $dist      = 'Math-RiceMath-Sequences-v0.1.1';
    my $data      = decode_json( $tar->get_content("$dist/META.json") );
    my $validator = CPAN::Meta::Validator->new($data);
    ok( $validator->is_valid, 'META.json validates' ) or diag( $validator->errors );
    is( $data->{'meta-spec'}{version}, 2, 'meta-spec version 2' );
    is( $data->{author},               ['Kevin J. Rice <info@ricemath.com>'], 'author' );
    my %licenses = map { $_ => 1 } @{ $data->{license} };
    is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'dual license' );
    my $web = 'https://github.com/ricemath/ricemath-sequences';
    is( $data->{resources},
        {   homepage   => "$web/blob/HEAD/docs/perl.md",
            repository => { type => 'git', url => "$web.git", web => $web },
            bugtracker => { web  => "$web/issues" }
        },
        'release resources'
    );
    my $meta = CPAN::Meta->new($data);
    is( version->parse( $meta->version )->normal, 'v0.1.1', 'metadata release version' );

    # Given an archive outside the checkout, when tested, then bundled fixture replay passes.
    my $unpack = File::Temp->newdir( 'sequences-unpack-XXXXXX', TMPDIR => 1, CLEANUP => 1 );
    chdir "$unpack" or croak "chdir $unpack: $!";
    ok( Archive::Tar->extract_archive( File::Spec->catfile( $dest, $archives[0] ), 1 ),
        'unpack tarball outside the checkout' );
    chdir $dist or croak "chdir $dist: $!";
    _run_commands( [ $^X, 'Makefile.PL' ], [ $make, '-j', '2', 'test' ] );
    chdir $dest or croak "chdir $dest: $!";
}
chdir $cwd or croak "restore cwd: $!";

done_testing;

1;
