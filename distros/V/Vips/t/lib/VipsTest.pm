package VipsTest;

# Shared helpers of the tests.
#
#   use lib "$Bin/lib";
#   use VipsTest;
#
# Formats libvips may be built without (JPEG, PNG, WebP, TIFF ... come from
# optional libraries):
#
#   VipsTest::needs('.jpg');          # skip the test file (or the subtest
#                                     # it is called in) without JPEG
#   SKIP: {
#       skip 'no WebP', 1 unless VipsTest::has_format('.webp');
#       ...
#   }
#
# Test data: input_file() is t/data/input.jpg (309x309 sRGB JPEG),
# input_data() its bytes. callback_source($bytes, seek => 1) is a
# Vips::Source reading $bytes through Perl callbacks. near() compares numbers.

use strict;
use warnings;
use File::Spec;
use Test::More ();
use Vips::Image;
use Vips::Source;

my $DATA_DIR = File::Spec->catdir((File::Spec->splitpath(File::Spec->rel2abs(__FILE__)))[0, 1],
    File::Spec->updir, 'data');

# True when libvips can save (and so, from the same library, load) the
# format of a file suffix.
sub has_format {
    my ($suffix) = @_;
    return defined Vips::Operation::_foreign_find_save("x$suffix", 1);
}

# True when libvips skips blocked loaders while it looks for a loader
# (8.15.1 and later). Earlier versions find a blocked loader, and loading
# then fails with "operation is blocked".
sub skips_blocked_loaders {
    my ($major, $minor, $micro) = Vips::version();
    return sprintf('%03d%03d%03d', $major, $minor, $micro) ge '008015001';
}

# plan skip_all unless all formats are available. Call it before
# `plan tests => ...`; inside a subtest it skips only that subtest.
sub needs {
    my @missing = grep { !has_format($_) } @_;
    Test::More::plan(skip_all => "libvips is built without @missing support") if @missing;
    return;
}

sub input_file { File::Spec->catfile($DATA_DIR, 'input.jpg') }

sub input_data {
    my $file = input_file();
    open my $f, '<:raw', $file or die "Can't open $file: $!";
    local $/;
    return scalar <$f>;
}

# A source reading $bytes through a read callback, and a seek callback
# unless seek => 0.
sub callback_source {
    my ($bytes, %opt) = @_;
    my $pos = 0;
    my %callbacks = (read => sub {
        my $chunk = substr($bytes, $pos, $_[0]);
        $pos += length $chunk;
        return $chunk;
    });
    $callbacks{seek} = sub {
        my ($offset, $whence) = @_;
        $pos = $whence == 0 ? $offset : $whence == 1 ? $pos + $offset : length($bytes) + $offset;
        return $pos;
    } if $opt{seek} // 1;
    return Vips::Source->new_from_callbacks(%callbacks);
}

# ok() when $got is within $eps (default 1e-6) of $expected.
sub near {
    my ($got, $expected, $name, $eps) = @_;
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    my $ok = Test::More::ok(abs($got - $expected) < ($eps // 1e-6), $name);
    Test::More::diag("got $got, expected $expected") unless $ok;
    return $ok;
}

1;
