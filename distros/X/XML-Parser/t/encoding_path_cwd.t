use strict;
use warnings;
use Test::More tests => 8;
use Cwd ();
use File::Spec ();
use File::Temp ();

use XML::Parser;
use XML::Parser::Expat;

# Encoding maps must not be loaded from the current working directory
# unless the caller explicitly asks for a path. The encoding name in a
# document's XML declaration is attacker-controlled, so searching the
# working directory would let a planted .enc file be loaded.

# Build a minimal single-byte encoding map named PLANTEDENC that maps
# every byte to the same code point, so a document declaring
# encoding="plantedenc" parses successfully if (and only if) it is loaded.
sub build_enc {
    my ($name) = @_;
    return pack( "N", 0xfeebface )
      . pack( "a40", $name )
      . pack( "n", 0 )    # prefixes size
      . pack( "n", 0 )    # bytemap size
      . pack( "N256", 0 .. 255 );
}

my $tmpdir = File::Temp->newdir();
my $encfile = File::Spec->catfile( $tmpdir, 'plantedenc.enc' );
{
    open( my $fh, '>', $encfile ) or die "Cannot create $encfile: $!";
    binmode $fh;
    print $fh build_enc('PLANTEDENC');
    close $fh;
}

my $doc = qq{<?xml version="1.0" encoding="plantedenc"?>\n<doc>ok</doc>\n};

ok( !grep( { $_ eq File::Spec->curdir } @XML::Parser::Expat::Encoding_Path ),
    'default @Encoding_Path does not contain the current directory' );

# Sanity check: the crafted map is valid when loaded by absolute path.
{
    my $name = eval { XML::Parser::Expat::load_encoding($encfile) };
    is( $name, 'PLANTEDENC', 'crafted encoding map loads by absolute path' )
      or diag("Error: $@");
    delete $XML::Parser::Expat::Encoding_Table{PLANTEDENC};
}

my $orig_cwd = Cwd::getcwd();
chdir $tmpdir or die "Cannot chdir to $tmpdir: $!";

# Bare name: must not be found in the current directory.
{
    my $name = eval { XML::Parser::Expat::load_encoding('plantedenc') };
    like( $@, qr/Couldn't open encmap .*not found in \@Encoding_Path/s,
        'bare encoding name is not loaded from the current directory' );
    ok( !exists $XML::Parser::Expat::Encoding_Table{PLANTEDENC},
        'nothing was added to %Encoding_Table' );
}

# A document naming the encoding must not pick up the planted file.
{
    my $text = '';
    my $p = XML::Parser->new( Handlers => { Char => sub { $text .= $_[1] } } );
    my $ok = eval { $p->parse($doc); 1 };
    ok( !$ok && $text eq '',
        'document declaring encoding="plantedenc" does not load it from cwd' );
    delete $XML::Parser::Expat::Encoding_Table{PLANTEDENC};
}

# An explicit relative path is the caller's choice and still works.
{
    # Use a literal path: on Win32, File::Spec->catfile(curdir, ...)
    # canonicalises '.\plantedenc' down to the bare name 'plantedenc'.
    my $rel = './plantedenc';
    my $name = eval { XML::Parser::Expat::load_encoding($rel) };
    is( $name, 'PLANTEDENC', 'explicit relative path still loads from cwd' )
      or diag("Error: $@");
    delete $XML::Parser::Expat::Encoding_Table{PLANTEDENC};
}

chdir $orig_cwd or die "Cannot chdir back to $orig_cwd: $!";

# Adding the directory to @Encoding_Path makes the bare name resolvable.
{
    local @XML::Parser::Expat::Encoding_Path =
      ( @XML::Parser::Expat::Encoding_Path, "$tmpdir" );

    my $name = eval { XML::Parser::Expat::load_encoding('plantedenc') };
    is( $name, 'PLANTEDENC', 'bare name loads once its directory is in @Encoding_Path' )
      or diag("Error: $@");

    my $text = '';
    my $p = XML::Parser->new( Handlers => { Char => sub { $text .= $_[1] } } );
    eval { $p->parse($doc) };
    is( $text, 'ok', 'document using the encoding parses via @Encoding_Path' )
      or diag("Error: $@");
    delete $XML::Parser::Expat::Encoding_Table{PLANTEDENC};
}
