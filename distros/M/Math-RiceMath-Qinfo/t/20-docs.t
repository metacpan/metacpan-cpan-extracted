#!/usr/bin/env perl
use strict;
use warnings;
use Test2::V0;
use Carp                  qw(croak);
use File::Spec            ();
use File::Temp            qw(tempfile);
use FindBin               ();
use Math::RiceMath::Qinfo ();

# An unpacked tarball has no repository around it.
plan( skip_all => 'repository checkout required' )
    if !-f File::Spec->catfile( $FindBin::Bin, File::Spec->updir, File::Spec->updir, 'Cargo.toml' );

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "close $path: $!";
    return $text;
}

my $root     = File::Spec->catdir( $FindBin::Bin, '..', '..' );
my $doc_path = File::Spec->catfile( $root, 'docs', 'perl.md' );
ok( -f $doc_path, 'Perl document exists' ) or bail_out('Perl document is missing');
my $doc = read_text($doc_path);

# Given page examples, when each runs in both number precisions, then its printed output matches.
my $perl_block     = qr/^```perl\n(.*?)^```\n/msx;
my $text_block     = qr/\s*```text\n(.*?)^```$/msx;
my @examples       = $doc =~ m{$perl_block$text_block}gmsx;
my $example_script = File::Spec->catfile( $root, 'perl', 'examples', 'example.pl' );
is( $examples[0], read_text($example_script), 'quick start preserves the example script' );
my $blocks = () = $doc =~ m{^```perl$}gmsx;
is( scalar @examples, 2 * $blocks, 'every Perl example has expected output' );
ok( $blocks >= 56, 'quick starts and all function examples exist' );
{
    local $SIG{ALRM} = sub { croak 'document examples exceeded 50 seconds' };
    alarm 50;
    for ( my $i = 0; $i < @examples; $i += 2 ) {
        my ( $source, $expected ) = @examples[ $i, $i + 1 ];
        for my $single ( 0, 1 ) {
            next if $single && $i < 4;
            my $program = $source;
            if ($single) {
                $program =~ s/Math::RiceMath::Qinfo::(\w+)\(/Math::RiceMath::Qinfo::$1\_f32(/gmsx;
            }
            my ( $fh, $script ) = tempfile( 'qinfo-doc-XXXXXXXX', TMPDIR => 1, UNLINK => 1 );
            print {$fh} $program or croak "write example: $!";
            close $fh            or croak "close example: $!";
            open my $run, '-|', $^X, '-I' . File::Spec->catdir( $root, 'perl', 'lib' ), $script
                or croak "run example: $!";
            my $actual = do { local $/ = undef; <$run> };
            my $label  = 'example ' . ( $i / 2 + 1 ) . ( $single ? ' f32' : ' f64' );
            ok( close($run), "$label exits successfully" );
            is( $actual, $expected, "$label output" );
        }
    }
    alarm 0;
}

# Given public exports, when the page is read, then every function has the required user fields.
for my $name (@Math::RiceMath::Qinfo::EXPORT_OK) {
    like( $doc, qr/`\Q$name\E`/msx, "document names export $name" );
    next if $name =~ m{_f32\z}msx;
    my $start     = qr/^\#{3}[ ]\Q$name\E\n/msx;
    my $body      = qr/(.*?)(?=^\#|\z)/msx;
    my ($section) = $doc =~ m{$start$body}msx;
    ok( defined $section, "section for $name" );
    for my $label ( 'In plain words', qw(Call Inputs Result Errors Example Method) ) {
        like( $section // q{}, qr/\*\*\Q$label\E:\*\*/msx, "$name has $label" );
    }
    like(
        $section // q{},
        qr/\Q| Name | Type | Unit | Meaning | Limits |\E/msx,
        "$name has input columns"
    );
    like( $section // q{}, qr/^```perl$/msx, "$name has an executable example" );
    like( $section // q{}, qr/Math::RiceMath::Qinfo::\Q$name\E\(/msx, "$name has qualified call" );
}
for my $heading (
    'Install',      'Quick start', 'Functions',     'Errors',
    'Number types', 'Accuracy',    'Release notes', 'Help',
    'Technical notes'
    )
{
    like( $doc, qr/^\#{2}[ ]\Q$heading\E$/msx, "page has $heading" );
}
like( $doc, qr/<!--[ ]user-page[ ]-->\s*\z/msx, 'user footer ends the page' );

done_testing;

1;
