#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Image::Pixels qw(decode encode);

# What a picture says beside its pixels is handed to encode as a hash with a
# list of hashes in it, and any of it may be something whose value is
# fetched when it is read: a tied hash, a tied list, a tied scalar, an
# object that turns itself into a string. t/05-arguments.t holds every
# function to its arguments. This holds encode to what lies inside one of
# them.
#
# The rule is the rule of every door, two halves deep: each thing is fetched
# once, in the first half, and nothing is pointed at until all of it has
# been. So what a fetch does to something else that was handed over is seen
# or is not seen, and is never half seen.

eval { alarm 300 };

sub said {
    my ($code, @given) = @_;
    my $got;
    return $got if eval { $got = $code->(@given); 1 };
    (my $why = "died: $@") =~ s/ at \S+ line \d+\.\n\z//;
    return $why;
}

my $block   = "II\x2A\x00" . pack('V v', 8, 1) . pack('v v V v v', 0x0112, 3, 1, 6, 0) . pack('V', 0);
my $profile = pack('N', 132) . ("\0" x 12) . 'RGB XYZ ' . ("\0" x 12) . 'acsp' . ("\0" x 88) . pack('N', 0);
my $packet  = '<x:xmpmeta xmlns:x="adobe:ns:meta/"/>';
my %dot     = (width => 2, height => 1, rgba => "\x10\x20\x30\xFF\x40\x50\x60\xFF");
my @pieces  = ({ keyword => 'Title', text => 'a title', language => 'en', translated => 'Titre' }, { keyword => 'Comment', text => 'a comment' });
my %plain   = (exif => $block, icc => $profile, xmp => $packet, text => \@pieces);
my $want    = encode(\%dot, format => 'png', meta => \%plain);
isnt($want, encode(\%dot, format => 'png'), 'a picture of two pixels that says all four things is written as other bytes than the two pixels alone');

# ---- things that count how often they are fetched ---------------------------------

{
    package Image::Pixels::CountedHash;
    sub TIEHASH  { my ($class, $of, $seen) = @_; return bless { of => $of, seen => $seen }, $class }
    sub FETCH    { my ($self, $key) = @_; $self->{seen}{"fetch $key"}++; return $self->{of}{$key} }
    sub EXISTS   { my ($self, $key) = @_; $self->{seen}{"exists $key"}++; return exists $self->{of}{$key} }
    sub FIRSTKEY { my ($self) = @_; $self->{seen}{keys}++; my @keys = sort keys %{ $self->{of} }; return $keys[0] }
    sub NEXTKEY  { return }
    sub STORE    { my ($self, $key) = @_; $self->{seen}{"store $key"}++; return }
    sub DELETE   { my ($self, $key) = @_; $self->{seen}{"delete $key"}++; return }

    package Image::Pixels::CountedList;
    sub TIEARRAY  { my ($class, $of, $seen) = @_; return bless { of => $of, seen => $seen }, $class }
    sub FETCH     { my ($self, $at) = @_; $self->{seen}{"fetch $at"}++; return $self->{of}[$at] }
    sub FETCHSIZE { my ($self) = @_; $self->{seen}{size}++; return scalar @{ $self->{of} } }
    sub STORE     { my ($self, $at) = @_; $self->{seen}{"store $at"}++; return }
    sub STORESIZE { my ($self) = @_; $self->{seen}{resize}++; return }

    package Image::Pixels::CountedScalar;
    sub TIESCALAR { my ($class, $value, $seen, $name) = @_; return bless { value => $value, seen => $seen, name => $name }, $class }
    sub FETCH     { my ($self) = @_; $self->{seen}{ $self->{name} }++; return $self->{value} }
    sub STORE     { my ($self) = @_; $self->{seen}{"store $self->{name}"}++; return }

    package Image::Pixels::Says;
    use overload '""' => sub { $_[0]{seen}{ $_[0]{name} }++; return $_[0]{text} }, fallback => 1;
}

# ---- a tied hash of what is said ---------------------------------------------------

{
    my %seen;
    tie my %meta, 'Image::Pixels::CountedHash', { %plain, note => 'not one of the four', format => 'jpeg' }, \%seen;
    is(encode(\%dot, format => 'png', meta => \%meta), $want, 'a meta that is a tied hash is written as the things it gives');
    is_deeply(\%seen, { 'fetch exif' => 1, 'fetch icc' => 1, 'fetch xmp' => 1, 'fetch text' => 1 }, 'each of the four is fetched once, and nothing else is asked of it: not whether a name is there, not what its names are, and not the two names it has that are none of the four');

    %seen = ();
    is(encode({ %dot, meta => \%meta }, format => 'png'), $want, 'riding along in a picture, it is written the same');
    is_deeply(\%seen, { 'fetch exif' => 1, 'fetch icc' => 1, 'fetch xmp' => 1, 'fetch text' => 1 }, 'with each of the four fetched once');

    %seen = ();
    is(encode({ %dot, meta => \%meta }, format => 'png', meta => \%plain), $want, 'where something is named in its place, what is named is written');
    is_deeply(\%seen, {}, 'and what rode along is not looked into at all');
    %seen = ();
    is(encode({ %dot, meta => \%meta }, format => 'png', meta => {}), encode(\%dot, format => 'png'), 'nor is it where nothing is named in its place');
    is_deeply(\%seen, {}, 'which writes the pixels alone');
}

# ---- a tied list of text, and tied pieces of it ---------------------------------------

{
    my (%list_seen, @piece_seen);
    my @tied_pieces = map { my $at = $_; tie my %piece, 'Image::Pixels::CountedHash', { %{ $pieces[$at] }, note => 1 }, ($piece_seen[$at] = {}); \%piece } 0 .. $#pieces;
    tie my @text, 'Image::Pixels::CountedList', \@tied_pieces, \%list_seen;
    is(encode(\%dot, format => 'png', meta => { %plain, text => \@text }), $want, 'text that is a tied list of tied hashes is written as the pieces they give');
    is_deeply(\%list_seen, { size => 1, 'fetch 0' => 1, 'fetch 1' => 1 }, 'the list is asked once how long it is, and for each piece once');
    is_deeply(\@piece_seen, [ ({ 'fetch keyword' => 1, 'fetch text' => 1, 'fetch language' => 1, 'fetch translated' => 1 }) x 2 ],
        'and each piece for each of its four once, and for nothing else');
}

# ---- tied scalars and objects, wherever one can be ---------------------------------------

{
    my %seen;
    my %meta = (text => [ {}, {} ]);
    tie $meta{$_}, 'Image::Pixels::CountedScalar', $plain{$_}, \%seen, $_ for qw(exif icc xmp);
    for my $at (0, 1) {
        tie $meta{text}[$at]{$_}, 'Image::Pixels::CountedScalar', $pieces[$at]{$_}, \%seen, "$_ $at" for keys %{ $pieces[$at] };
    }
    is(encode(\%dot, format => 'png', meta => \%meta), $want, 'a meta whose every value is a tied scalar is written as the values they give');
    is_deeply(\%seen, { exif => 1, icc => 1, xmp => 1, 'keyword 0' => 1, 'text 0' => 1, 'language 0' => 1, 'translated 0' => 1, 'keyword 1' => 1, 'text 1' => 1 },
        'each fetched once, and none stored to');

    %seen = ();
    my $object = sub { my ($name, $text) = @_; return bless { name => $name, text => $text, seen => \%seen }, 'Image::Pixels::Says' };
    my %objects = (exif => $object->('exif', $block), icc => $object->('icc', $profile), xmp => $object->('xmp', $packet),
                   text => [ map { my $at = $_; +{ map { $_ => $object->("$_ $at", $pieces[$at]{$_}) } keys %{ $pieces[$at] } } } 0, 1 ]);
    is(encode(\%dot, format => 'png', meta => \%objects), $want, 'a meta whose every value is an object that turns itself into a string is written as those strings');
    is_deeply(\%seen, { exif => 1, icc => 1, xmp => 1, 'keyword 0' => 1, 'text 0' => 1, 'language 0' => 1, 'translated 0' => 1, 'keyword 1' => 1, 'text 1' => 1 },
        'each of which is asked for once');

    %seen = ();
    tie my $whole, 'Image::Pixels::CountedScalar', \%plain, \%seen, 'meta';
    is(encode(\%dot, format => 'png', meta => $whole), $want, 'a meta that is itself a tied scalar is fetched');
    is_deeply(\%seen, { meta => 1 }, 'once');
    # The scalar is tied where it stands in the hash, so that the fetch
    # counted is the writer's own. One copied into a new hash is fetched by
    # perl as it is copied, and by perl 5.18 and 5.20 twice.
    my %listed = %plain;
    tie $listed{text}, 'Image::Pixels::CountedScalar', \@pieces, \%seen, 'text';
    %seen = ();
    is(encode(\%dot, format => 'png', meta => \%listed), $want, 'and so is text that is one');
    is_deeply(\%seen, { text => 1 }, 'once');
}

# ---- the forms perl holds a string in ---------------------------------------------------------

{
    my %long = map { $_ => "$plain{$_}" } qw(exif icc xmp);
    utf8::upgrade($_) for values %long;
    my @long_pieces = map { my %piece = %$_; utf8::upgrade($_) for values %piece; \%piece } @pieces;
    my %kept = %long;
    is(encode(\%dot, format => 'png', meta => { %long, text => \@long_pieces }), $want, 'bytes that perl holds in its longer form are the same bytes');
    ok(!(grep { !utf8::is_utf8($long{$_}) || $long{$_} ne $kept{$_} } keys %long), 'and the caller\'s own are left as they were, in the form they were in');
    my %numbers = (text => [ { keyword => 2026, text => 12.5 } ]);
    is_deeply(decode(encode(\%dot, format => 'png', meta => \%numbers))->{meta}{text}, [ { keyword => '2026', text => '12.5' } ], 'a number is the letters it is written in');
}

# ---- a fetch that changes something else that was handed over ------------------------------------

{
    package Image::Pixels::Runs;
    sub TIESCALAR { return bless { code => $_[1] }, $_[0] }
    sub FETCH     { return $_[0]{code}->() }
}
{
    # The picture is read before what is said beside it. A fetch of what
    # is said that puts other pixels in the picture is answered as every
    # door answers such a thing: for the pixels as they were, or for the
    # pixels as they were left, or with a refusal, and never for bytes that
    # are no longer anyone's.
    my %picture = %dot;
    my %meta    = %plain;
    tie $meta{exif}, 'Image::Pixels::Runs', sub { $picture{rgba} = "\xFF" x 8; return $block };
    my $got = said(\&encode, \%picture, format => 'png', meta => \%meta);
    ok($got eq $want || $got eq encode({ %dot, rgba => "\xFF" x 8 }, format => 'png', meta => \%plain) || $got eq 'died: an argument was changed while the others were being read',
        'a fetch of the Exif block that changes the pixels is answered for the pixels as they were or as they were left, or is refused') or diag(substr $got, 0, 100);
    is($picture{rgba}, "\xFF" x 8, 'and the picture is changed, as its owner changed it');

    # One that leaves pixels of another length is refused, since the sides
    # were read already and are the sides of the pixels that were there.
    my %grown = %dot;
    tie $meta{exif}, 'Image::Pixels::Runs', sub { $grown{rgba} = "\xFF" x 16; return $block };
    $got = said(\&encode, \%grown, format => 'png', meta => \%meta);
    ok($got eq $want || $got =~ /\Adied: (?:encode: rgba is 16 bytes, which is not four for each of 2 by 1 pixels|an argument was changed while the others were being read)\z/,
        'and one that leaves more pixels than the sides it was read with is not written as a picture of those sides') or diag(substr $got, 0, 100);

    # And the other way round: a fetch that changes a thing which has not
    # been read yet is seen, whole.
    my %later = %plain;
    tie $later{exif}, 'Image::Pixels::Runs', sub { $later{xmp} = '<other/>'; return $block };
    is(encode(\%dot, format => 'png', meta => \%later), encode(\%dot, format => 'png', meta => { %plain, xmp => '<other/>' }),
        'a fetch of the Exif block that changes the packet, which is read after it, is seen: the packet that is written is the new one');

    # A fetch that changes what was already read: the old, the new, or a
    # refusal.
    my %earlier = %plain;
    my $exif    = $block;
    $earlier{exif} = $exif;
    tie $earlier{xmp}, 'Image::Pixels::Runs', sub { $earlier{exif} = 'x' x 4000; return $packet };
    $got = said(\&encode, \%dot, format => 'png', meta => \%earlier);
    ok($got eq $want || $got eq encode(\%dot, format => 'png', meta => { %plain, exif => 'x' x 4000 }) || $got eq 'died: an argument was changed while the others were being read', 'a fetch of the packet that puts another Exif block where one was read already is answered for the old one or the new, or is refused: never for half of each')
        or diag(substr $got, 0, 100);
}

# ---- a fetch that dies ---------------------------------------------------------------------------

{
    my (@other, $tried);
    for my $where (qw(exif icc xmp text), 'keyword 0', 'text 1') {
        my %meta = (%plain, text => [ map { +{ %$_ } } @pieces ]);
        my $slot = $where =~ /\A(\w+) (\d)\z/ ? \$meta{text}[$2]{$1} : \$meta{$where};
        tie $$slot, 'Image::Pixels::Runs', sub { die "the fetch of $where died\n" };
        Image::Pixels::_allocator_hook(-1);
        my $got  = eval { encode(\%dot, format => 'png', meta => \%meta); 1 } ? 'no death' : $@;
        my $left = Image::Pixels::_allocator_live();
        Image::Pixels::_allocator_restore();
        $tried++;
        push @other, "$where: $got, with $left held" unless $got eq "the fetch of $where died\n" && $left == 0;
    }
    is_deeply(\@other, [], "a fetch that dies takes the call with it, from each of $tried places in what is said, and nothing is left held");
    is(encode(\%dot, format => 'png', meta => \%plain), $want, 'and the next call works');
}

# ---- the door's other arguments are read as they were -----------------------------------------------

is(said(\&encode, \%dot, format => 'png', meta => \%plain, quality => 5), 'died: encode: a png has no use for quality', 'a setting the kind has no use for is still refused with something said beside the pixels');
is(said(\&encode, \%dot, format => 'png', mate => \%plain), "died: encode does not know 'mate'", 'and a name that is not meta is not known');
is(said(\&encode, \%dot, format => 'nothing', meta => 'words'), 'died: encode: meta is a hash of exif, icc, xmp and text', 'what is said is read before the kind is, so its shape is what is wrong first');
is(said(\&encode, { %dot, rgba => 'short' }, format => 'bmp', meta => { exif => $block }), 'died: encode: a bmp has no use for exif', 'and what does not fit the kind is said before the pixels are counted');

done_testing;
