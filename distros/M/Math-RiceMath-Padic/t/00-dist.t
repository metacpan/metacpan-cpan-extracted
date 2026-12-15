package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use ExtUtils::Manifest qw(maniread);
use File::Find         ();
use File::Spec         ();
use FindBin            ();
use version            ();

my $root = File::Spec->catdir( $FindBin::Bin, File::Spec->updir );

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    binmode $fh or croak "binmode: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "close: $!";
    return $text;
}

my @files;
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            return if -d $File::Find::name;
            my $rel = File::Spec->abs2rel( $File::Find::name, $root );
            $rel =~ s{\\}{/}gmsx;
            push @files, $rel;
        },
    },
    $root
);
my @generated = (
    qr{^blib/}msx,                qr{^Makefile$}msx,
    qr{^pm_to_blib}msx,           qr{^MYMETA}msx,
    qr{^META[.](?:yml|json)$}msx, qr{^Makefile\.old$}msx
);
@files = sort grep {
    my $f = $_;
    !grep { $f =~ $_ } @generated;
} @files;

my @listed = sort keys %{ maniread( File::Spec->catfile( $root, 'MANIFEST' ) ) };
@listed = grep { !m{^META[.](?:yml|json)$}msx } @listed;

is( \@files, \@listed, 'every file of perl/ is in MANIFEST and every line exists' );

require Math::RiceMath::Padic;
ok( version::is_strict($Math::RiceMath::Padic::VERSION), '$VERSION is a strict version' );

my $cargo = File::Spec->catfile( $root, File::Spec->updir, 'Cargo.toml' );
if ( -f $cargo ) {
    my $version;
    open my $cf, '<', $cargo or croak "Cargo.toml: $!";
    while ( my $line = <$cf> ) {
        if ( $line =~ m{^version\s*=\s*"([^"]+)"}msx ) { $version = $1; last }
    }
    close $cf or croak "close: $!";
    is( $Math::RiceMath::Padic::VERSION =~ s{\Av}{}msxr, $version, '$VERSION equals Cargo.toml' );
}
ok( Math::RiceMath::Padic->can('import'), 'the module loads' );

my $source = File::Spec->catdir( $root, File::Spec->updir, 'tests' );
if ( -d File::Spec->catdir( $source, 'fixtures' ) ) {
    my $bundled = File::Spec->catdir( $FindBin::Bin, 'fixtures' );
    opendir my $dh, $bundled or croak "fixtures: $!";
    my @names = sort grep { !m{\A[.]}msx } readdir $dh;
    closedir $dh or croak "closedir: $!";
    for my $name (@names) {
        my ($origin) = grep { -f $_ }
            map { File::Spec->catfile( $source, $_, $name ) } qw(fixtures data);
        ok( defined $origin, "$name has a source in tests/" );
        next if !defined $origin;
        ok( slurp($origin) eq slurp( File::Spec->catfile( $bundled, $name ) ),
            "$name equals its source" );
    }
}

my $workflow = File::Spec->catfile( $root, File::Spec->updir, '.github', 'workflows', 'cpan.yml' );
if ( -f $workflow ) {
    my $yaml = slurp($workflow);
    like( $yaml, qr{workflow_dispatch}msx,   'cpan.yml triggers on workflow_dispatch' );
    like( $yaml, qr{'v[*]'}msx,              'cpan.yml triggers on v* tags' );
    like( $yaml, qr{'perl-v[*]'}msx,         'cpan.yml triggers on perl-v* tags' );
    like( $yaml, qr{environment:\s*cpan}msx, 'cpan.yml publishes in environment cpan' );
    like( $yaml, qr{cpan-upload}msx,         'cpan.yml runs cpan-upload' );
    like(
        $yaml,
        qr{github[.]event_name\s*==\s*'push'}msx,
        'cpan.yml gates publish on a push event'
    );
    like( $yaml, qr{refs/tags/perl-v}msx, 'cpan.yml gates publish on a perl-v tag' );
    like(
        $yaml,
        qr{fastapi[.]metacpan[.]org/v1/release}msx,
        'cpan.yml checks MetaCPAN for an existing release'
    );
}

done_testing;

1;
