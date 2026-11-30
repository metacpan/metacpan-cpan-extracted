#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use Image::Pixels qw(decode decode_file encode);

# The few things an argument can be that no other test hands over: a number
# that perl keeps in a way of its own, a word that was once used as a
# number, a reference that is somebody's object, and an argument that is
# changed by the reading of another.

eval { alarm 120 };

my $png_at = 't/data/smoke/smoke.png';
my $png    = do { open my $in, '<:raw', $png_at or die "cannot read $png_at: $!"; local $/; <$in> };
my $drawn  = decode($png) or die 'the small picture is not drawn';
my $pixels = $drawn->{width} * $drawn->{height};

# What a call gives, or the words it died with, less where it died.
sub said {
    my ($code, @given) = @_;
    my $got;
    unless (eval { $got = $code->(@given); 1 }) {
        (my $why = "died: $@") =~ s{ at \S+ line \d+\.\n\z}{};
        return $why;
    }
    return !defined $got ? 'gave undef' : ref $got ? "gave $got->{width} by $got->{height}" : 'gave bytes';
}

my $not_most = 'died: decode: most is a whole number from 0 to 9007199254740992';
my $whole    = "gave $drawn->{width} by $drawn->{height}";

# ---- numbers -----------------------------------------------------------------------

{
    # A word is no number, and is none after it has been used as one, which
    # leaves perl remembering the nought it was taken for.
    my $word = 'many';
    {
        no warnings 'numeric';
        my $sum = $word + 1;
    }
    is(said(\&decode, $png, most => $word), $not_most, 'a word that has been used as a number is still no number');

    # Text is read as what it says, and what it says may not be a power of
    # ten. Once perl has used it as a number it is a number, and is read as
    # the one it is.
    is(said(\&decode, $png, most => '1e3'), $not_most, 'text that spells a number as a power of ten is not a whole number as it is written');
    my $power = '1e3';
    my $used  = $power + 0;
    is(said(\&decode, $png, most => $power), $whole, 'the same text, once perl has used it as a number, is the thousand it is');

    {
        no warnings;
        is(said(\&decode, $png, most => *STDOUT), $not_most, 'a file handle by its name is no number');
    }

    # A whole number past 2**53 either way, held as an integer and not as a
    # floating point number: so only where perl's integers are 64 bits.
    SKIP: {
        skip 'this perl holds no integer past 2**53', 4 unless $Config{ivsize} >= 8;
        is(said(\&decode, $png, most => 9007199254740993), $not_most, 'an integer one past the largest every perl holds whole is refused');
        is(said(\&decode, $png, most => -9007199254740993), $not_most, 'and so is one that far under nought');
        is(said(\&decode, $png, most => 9223372036854775807), $not_most, 'and the largest integer with a sign');
        is(said(\&decode, $png, most => ~0), $not_most, 'and the largest there is, which perl keeps with no sign');
    }
    SKIP: {
        # Here an integer with no sign is one from 2**31 to 2**32 - 1, which
        # is a whole number like any other.
        skip 'this perl keeps no integer with no sign that is under 2**53', 1 if $Config{ivsize} >= 8;
        is(said(\&decode, $png, most => ~0), $whole, 'the largest integer there is, which perl keeps with no sign, is leave for that many pixels');
    }
    is(said(\&decode, $png, most => $pixels), $whole, 'and leave for exactly the pixels there are is leave');
}

# ---- a reference -------------------------------------------------------------------

{
    my $object = bless { bytes => $png }, 'Image::Pixels::NoText';
    is(said(\&decode, $object), 'died: a reference is not bytes', 'an object that does not turn itself into text is not bytes');
    is(said(\&decode, \$png), 'died: a reference is not bytes', 'nor is a reference to the bytes');

    # An object that knows how to be added and not how to be read.
    {
        package Image::Pixels::Sums;
        use overload '+' => sub { 42 }, fallback => 0;
    }
    my $sums = bless {}, 'Image::Pixels::Sums';
    like(said(\&decode, $sums), qr/\Adied: (?:a reference is not bytes|Operation "\S+": no method found)/, 'nor is an object that can be added and cannot be read as text');

    {
        package Image::Pixels::Text;
        use overload '""' => sub { $_[0]{bytes} }, fallback => 1;
    }
    is(said(\&decode, bless { bytes => $png }, 'Image::Pixels::Text'), $whole, 'an object that turns itself into the bytes of a picture is those bytes');
}

# ---- an argument changed by the reading of another ---------------------------------

{
    package Image::Pixels::Meddles;
    sub TIESCALAR { my ($class, $does, $gives) = @_; return bless { does => $does, gives => $gives // 1000 }, $class }
    sub FETCH     { my ($self) = @_; $self->{does}->(); return $self->{gives} }
}

# What a call made here, with the caller's own scalars and no copy of them
# between, died with. said, above, hands on copies, and a copy is not what
# the reading of another argument changes.
sub died {
    my ($call) = @_;
    return 'did not die' if eval { $call->(); 1 };
    (my $why = "died: $@") =~ s{ at \S+ line \d+\.\n\z}{};
    return $why;
}

{
    # The bytes are the caller's own scalar, looked at before most is read.
    # Reading most runs the caller's code, which here makes the bytes into
    # something that is no longer plain bytes. The pointer has not been
    # taken yet, and when it is asked for, the change is seen.
    my $changed = 'died: an argument was changed while the others were being read';
    my $bytes   = $png;
    tie my $most, 'Image::Pixels::Meddles', sub { utf8::upgrade($bytes) };
    is(died(sub { decode($bytes, most => $most) }), $changed, 'bytes that the reading of another argument turns into characters are not read');
    ok(utf8::is_utf8($bytes), 'and they are as that reading left them');

    $bytes = $png;
    tie my $gone, 'Image::Pixels::Meddles', sub { undef $bytes };
    is(died(sub { decode($bytes, most => $gone) }), $changed, 'nor are bytes that the reading of another argument takes away');

    $bytes = $png;
    tie my $same, 'Image::Pixels::Meddles', sub { $bytes .= '' };
    is(died(sub { decode($bytes, most => $same) }), 'did not die', 'bytes that it leaves as plain bytes are read');

    my $path = $png_at;
    tie my $moved, 'Image::Pixels::Meddles', sub { utf8::upgrade($path) };
    is(died(sub { decode_file($path, most => $moved) }), $changed, 'and a path is held to the same');

    # The pixels of a picture handed to encode, changed by the reading of
    # the name of its kind.
    my %picture = %$drawn;
    tie my $kind, 'Image::Pixels::Meddles', sub { utf8::upgrade($picture{rgba}) }, 'png';
    is(died(sub { encode(\%picture, format => $kind) }), $changed, 'pixels that the reading of another argument turns into characters are not written');
    %picture = %$drawn;
    tie my $plain, 'Image::Pixels::Meddles', sub { 1 }, 'png';
    is(died(sub { encode(\%picture, format => $plain) }), 'did not die', 'and with nothing changed by it, the same call writes them');
}

done_testing;
