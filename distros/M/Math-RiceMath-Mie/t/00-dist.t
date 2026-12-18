package main;

use strict;
use warnings;

require Test2::V0;
Test2::V0->import;
use Carp       qw(croak);
use Cwd        qw(abs_path);
use File::Find qw(find);
use File::Spec;
use FindBin;
use Math::RiceMath::Mie ();
use version             ();

my $dist = abs_path( File::Spec->catdir( $FindBin::Bin, '..' ) );

sub read_lines {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot open $path: $!";
    my @lines = <$handle>;
    close $handle or croak "Cannot close $path: $!";
    chomp @lines;
    return @lines;
}

my @manifest = grep { !m{\A(?:META|MYMETA)[.](?:yml|json)\b}xms }
    read_lines( File::Spec->catfile( $dist, 'MANIFEST' ) );
my @files;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            return if $File::Find::name =~ m{/(?:META|MYMETA)[.](?:yml|json)\z}xms;
            return if $File::Find::name =~ m{/blib/}xms;
            return if $File::Find::name =~ m{/(?:Makefile|pm_to_blib|MANIFEST[.]bak)\z}xms;
            push @files, File::Spec->abs2rel( $File::Find::name, $dist );
        },
    },
    $dist
);

is( [ sort @manifest ], [ sort @files ], 'MANIFEST lists every distribution file exactly once' );
for my $file (@manifest) {
    ok( -f File::Spec->catfile( $dist, $file ), "Manifest entry exists: $file" );
}

ok( version::is_strict($Math::RiceMath::Mie::VERSION), 'The version is a strict CPAN version' );
my $cargo_file = File::Spec->catfile( $dist, '..', 'Cargo.toml' );
if ( -f $cargo_file ) {
    my ($version) = map { /^version\s*=\s*"([^"]+)"/xms ? $1 : () } read_lines($cargo_file);
    ( my $perl_version = $Math::RiceMath::Mie::VERSION ) =~ s/\Av//xms;
    is( $perl_version, $version, 'Perl and Cargo versions agree' );
}
is( scalar @Math::RiceMath::Mie::EXPORT_OK, 88, 'The binding exports both precisions' );
ok( Math::RiceMath::Mie->can('import'), 'The module loads with an import method' );

if ( !-e File::Spec->catfile( $dist, '..', '.git' ) ) {
SKIP: {
        skip( 'repository checkout required: CPAN workflow checks', 8 );
    }
}
else {
    my $workflow = File::Spec->catfile( $dist, '..', '.github', 'workflows', 'cpan.yml' );
    ok( -f $workflow, 'The CPAN workflow exists' );
    my $workflow_text = join "\n", read_lines($workflow);
    like(
        $workflow_text,
        qr/tags:\s*\[\"v\*\",\s*\"perl-v\*\"\]/xms,
        'The CPAN workflow accepts v* tags'
    );
    like( $workflow_text, qr/\bperl-v\*/xms, 'The CPAN workflow accepts perl-v* tags' );
    like(
        $workflow_text,
        qr/^\s+workflow_dispatch:\s*$/xms,
        'The CPAN workflow supports manual runs'
    );
    like(
        $workflow_text,
        qr/^\s+environment:\s+cpan\s*$/xms,
        'Publishing uses the cpan environment'
    );
    like(
        $workflow_text,
        qr/fastapi[.]metacpan[.]org\/v1\/release/xms,
        'Publishing checks MetaCPAN for duplicates'
    );
    my $push_gate = qr/github[.]event_name\s*==\s*'push'/xms;
    my $v_tag     = qr/startsWith\(github[.]ref,\s*'refs\/tags\/v'\)/xms;
    my $perl_tag  = qr/startsWith\(github[.]ref,\s*'refs\/tags\/perl-v'\)/xms;
    like(
        $workflow_text,
        qr/^\s+if:\s*$push_gate\s*&&\s*\(${v_tag}\s*\|\|\s*${perl_tag}\)\s*$/xms,
        'Publishing is gated on tag pushes only'
    );
    like( $workflow_text, qr/\bcpan-upload\b/xms, 'Publishing uses cpan-upload' );
}

done_testing();

1;
