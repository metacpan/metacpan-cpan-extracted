use 5.010;
use strict;
use warnings;

# What the writer of macOS was given for each file of t/data/outside that
# holds metadata. tools/apple-tagged.pl makes the files from this list, and
# the tests hold what is read from them to it.
#
# A file is its name and its lines. A line of an item is the space of its
# key, the key, the kind of its value and the value. A key that begins hex:
# is four bytes.

package OutsideMeta;

sub files {
    return (
        [ 'apple-itunes.m4v',
          [ item => 'itsk', 'hex:a96e616d', text => "Tulip \xF0\x9F\x8C\xB7" ],
          [ item => 'itsk', 'hex:a9415254', text => "Caf\xC3\xA9" ],
          [ item => 'itsk', 'hex:a9636d74', text => 'a comment' ],
          [ item => 'itsk', 'hex:74726b6e', data => pack 'n4', 0, 3, 12, 0 ],
          [ item => 'itsk', 'hex:746d706f', int => 120 ],
          [ item => 'itsk', 'hex:636f7672', png => 'PICTURE' ] ],
        [ 'apple-udta.mov',
          [ item => 'udta', 'hex:a96e616d', text => 'Tulip' ],
          [ item => 'udta', 'hex:a9636d74', text => 'a comment' ],
          [ item => 'udta', 'hex:a978797a', text => '+51.5074-000.1278/' ] ],
        [ 'apple-3gpp.mp4',
          [ item => 'uiso', 'hex:7469746c', text => "Tulip \xF0\x9F\x8C\xB7" ],
          [ item => 'uiso', 'hex:70657266', text => "Caf\xC3\xA9" ],
          [ item => 'uiso', 'hex:61757468', text => 'An Author' ],
          [ item => 'uiso', 'hex:64736370', text => 'described' ],
          [ item => 'uiso', 'hex:63707274', text => '2026 LNATION' ],
          [ item => 'uiso', 'hex:676e7265', text => 'Abstract' ] ],
        [ 'apple-front.m4v',
          [ 'front' ],
          [ item => 'itsk', 'hex:a96e616d', text => 'Tulip' ],
          [ item => 'itsk', 'hex:a9415254', text => "Caf\xC3\xA9" ],
          [ item => 'itsk', 'hex:636f7672', png => 'PICTURE' ] ],
        [ 'apple-keys.mov',
          [ item => 'mdta', 'com.apple.quicktime.title', text => 'Tulip' ],
          [ item => 'mdta', 'com.apple.quicktime.location.ISO6709', text => '+51.5074-000.1278/' ],
          [ item => 'mdta', 'org.example.seed', text => "tulip \xF0\x9F\x8C\xB7" ],
          [ item => 'mdta', 'org.example.count', int => 7 ],
          [ item => 'mdta', 'org.example.ratio', float => '1.5' ] ],
        [ 'apple-head.mov',
          [ language => 'fra' ],
          [ transform => 0, 1, -1, 0, 48, 0 ] ],
    );
}

1;
