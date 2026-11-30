#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Image::Pixels;

# Every answer the engine has is a number with a name and with words of its
# own. The words are what a caller is told, so they are held here letter for
# letter, and the documentation is held to them.

my @errors = Image::Pixels::_errors();
is(scalar @errors, 12, 'six answers, each a name and its words');

my (@names, %words);
while (my ($name, $said) = splice @errors, 0, 2) {
    push @names, $name;
    $words{$name} = $said;
}
is_deeply(\@names, [qw(IMGPIX_OK IMGPIX_E_ARGUMENT IMGPIX_E_MEMORY IMGPIX_E_IMAGE IMGPIX_E_FILE IMGPIX_E_WRITE)], 'in the order of their numbers');
is(Image::Pixels::_error_count(), scalar @names, 'and the engine counts as many as are named');

is_deeply(\%words, {
    IMGPIX_OK         => 'ok',
    IMGPIX_E_ARGUMENT => 'invalid argument',
    IMGPIX_E_MEMORY   => 'more pixels than were allowed, or no memory for them',
    IMGPIX_E_IMAGE    => 'not a picture of a kind read here, or not a whole one',
    IMGPIX_E_FILE     => 'the file could not be read',
    IMGPIX_E_WRITE    => 'the file could not be written',
}, 'each says what it says');

my %seen;
$seen{$_}++ for values %words;
is(scalar keys %seen, scalar @names, 'and no two say the same');
is_deeply([ grep { !length || /[^\x20-\x7E]/ || /[.\n]\z/ } values %words ], [], 'each is plain words with no full stop');

# The header a consumer is given numbers the answers as the engine does.
SKIP: {
    my $header = 'include/imgpix_abi.h';
    skip "$header is not here", 2 unless -f $header;
    open my $in, '<', $header or die "cannot read $header: $!";
    my $text = do { local $/; <$in> };
    close $in;
    my %number = $text =~ /^#define\s+(IMGPIX_ABI_(?:OK|E_[A-Z]+))\s+(\d+)\b/mg;
    my @numbered = map { (my $abi = $_) =~ s/\AIMGPIX_/IMGPIX_ABI_/; $number{$abi} } @names;
    is_deeply(\@numbered, [ 0 .. $#names ], 'the header numbers them from nought in the same order');
    is(scalar(grep { /\AIMGPIX_ABI_(?:OK|E_)/ } keys %number), scalar @names, 'and has no answer the engine has not');
}

# What the documentation says a function croaks with is what it croaks with.
SKIP: {
    my $module = 'lib/Image/Pixels.pm';
    skip "$module is not here", 2 unless -f $module;
    open my $in, '<', $module or die "cannot read $module: $!";
    my $pod = do { local $/; <$in> };
    close $in;
    like($pod, qr/^=item C<\Q$words{IMGPIX_E_MEMORY}\E>$/m, 'the documentation gives the words for too many pixels as they are');
    unlike($pod, qr/\Q$words{IMGPIX_E_IMAGE}\E/, 'and not the words for what is no picture, which is answered with undef');
}

done_testing;
