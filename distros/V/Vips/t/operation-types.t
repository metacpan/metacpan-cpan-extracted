use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use File::Temp ();
use Test::More;

use Vips::Image;
use VipsTest;
use Vips::Const qw(:all);

my $xyz = Vips::Image->xyz(8, 4);
my $x   = $xyz->extract_band(0);

subtest 'enum arguments are integer constants' => sub {
    plan tests => 6;

    is_deeply($x->flip(VIPS_DIRECTION_HORIZONTAL)->getpoint(0, 0), [7], 'flip with constant');
    is_deeply($x->flip(1)->getpoint(0, 0), [0], 'flip with plain integer (vertical)');

    my $r = $x->resize(2, kernel => VIPS_KERNEL_NEAREST);
    is($r->width, 16, 'enum as optional argument');

    eval { $x->flip(99) };
    like($@, qr/Invalid value 99 for argument 'direction' \(VipsDirection\)/, 'invalid enum value croaks');

    eval { $x->flip('horizontal') };
    like($@, qr/Argument 'direction' must be a number/, 'enum as string is rejected');

    is($x->cast(VIPS_FORMAT_UCHAR)->format, VIPS_FORMAT_UCHAR, 'enum output is an integer');
};

subtest 'flags' => sub {
    VipsTest::needs('.jpg');
    plan skip_all => "jpegsave has no 'keep' option in this libvips (added in 8.15)"
        unless Vips::Operation->introspect('jpegsave')->{input_optional}{keep};
    plan tests => 2;

    my $jpg = $x->cast(VIPS_FORMAT_UCHAR)->write_to_buffer('.jpg', keep => VIPS_FOREIGN_KEEP_NONE);
    ok(length $jpg, 'flags argument accepted');

    eval { $x->cast(VIPS_FORMAT_UCHAR)->write_to_buffer('.jpg', keep => 1 << 20) };
    like($@, qr/Invalid flags/, 'invalid flags croak');
};

subtest 'array arguments' => sub {
    plan tests => 4;

    is_deeply($x->linear(2, 1)->getpoint(3, 0), [7], 'scalars accepted for VipsArrayDouble');
    is_deeply($x->linear([1, 2], [0, 1])->getpoint(3, 0), [3, 7], 'arrayrefs for VipsArrayDouble');

    eval { $x->linear([1, 'abc'], 0) };
    like($@, qr/element 1 is not a number/, 'non-number element croaks');

    # VipsArrayInt: composite modes
    my $rgba = Vips::Image->black(4, 4, bands => 3)->bandjoin(255)
        ->copy(interpretation => VIPS_INTERPRETATION_SRGB);
    my $out = $rgba->composite([$rgba, $rgba], [VIPS_BLEND_MODE_OVER, VIPS_BLEND_MODE_OVER]);
    is($out->bands, 4, 'VipsArrayInt from arrayref');
};

subtest 'blob' => sub {
    VipsTest::needs('.png');
    plan tests => 3;

    my $png = $x->cast(VIPS_FORMAT_UCHAR)->pngsave_buffer;
    ok(!ref $png, 'blob output is a plain string');
    is(substr($png, 0, 4), "\x89PNG", 'blob output has PNG signature');

    my $img = Vips::Image->pngload_buffer($png);
    is($img->width, 8, 'blob input from string');
};

subtest 'interpolate' => sub {
    plan tests => 3;

    my $a = $x->affine([2, 0, 0, 2], interpolate => 'bicubic');
    isa_ok($a, 'Vips::Image', 'affine with interpolator name');
    is($a->width, 16, 'affine width');

    eval { $x->affine([2, 0, 0, 2], interpolate => 'no-such') };
    like($@, qr/Unknown interpolator 'no-such'/, 'unknown interpolator croaks');
};

subtest 'boolean and int arguments' => sub {
    plan tests => 2;

    is(Vips::Image->grey(16, 4, uchar => 1)->format, VIPS_FORMAT_UCHAR, 'boolean option');
    is(Vips::Image->black(3, 3, bands => 2)->bands, 2, 'int option');
};

subtest 'constants for image arguments' => sub {
    plan tests => 4;

    is_deeply($x->add(10)->getpoint(3, 0), [13], 'number becomes constant image');
    is_deeply($x->add([10, 20])->getpoint(3, 0), [13, 23], 'arrayref becomes multi-band constant');
    is_deeply(Vips::Image->bandjoin([$x, 7])->getpoint(3, 0), [3, 7], 'constant inside VipsArrayImage');

    eval { Vips::Image->bandjoin([1, 2]) };
    like($@, qr/no image to match/, 'constants without any image croak');
};

subtest 'object arguments are type-checked' => sub {
    plan tests => 3;

    eval { Vips::Operation::_set_input('avg', 'in', 'not an image') };
    like($@, qr/Argument 'in' must be a Vips::Image/, 'string instead of image croaks');

    eval { Vips::Operation::_set_input('avg', 'in', Vips::Target->new_to_memory) };
    like($@, qr/Argument 'in' must be a Vips::Image/, 'wrong object class croaks');

    eval { Vips::Image->new_from_source($x, '') };
    ok($@, 'image instead of source croaks');
};

subtest 'optional outputs' => sub {
    plan tests => 7;

    # x + y has one maximum, at (7, 3): the position doesn't depend on how
    # libvips picks among equal values
    my $res = ($x + $xyz->extract_band(1))->max(x => 1, y => 1);
    is(ref $res, 'ARRAY', 'requested optional outputs give an arrayref');
    my ($max, $opt) = @$res;
    is($max, 10, 'required output');
    is_deeply($opt, { x => 7, y => 3 }, 'optional outputs x, y');

    ($max, $opt) = @{ $x->min(size => 2, out_array => 1, x_array => 1) };
    is($max, 0, 'min');
    is_deeply($opt->{out_array}, [0, 0], 'out_array with underscore name');
    is(scalar @{ $opt->{x_array} }, 2, 'x_array');

    is($x->max(x => 0), 7, 'false value does not request the output');
};

subtest 'several required outputs give an arrayref' => sub {
    plan tests => 4;

    my $img = Vips::Image->black(10, 10)->draw_rect(255, 2, 3, 4, 5, fill => 1);
    is_deeply($img->find_trim(background => [0], threshold => 10), [2, 3, 4, 5],
        'find_trim: left, top, width, height');

    my $profile = $img->profile;
    is(ref $profile, 'ARRAY', 'profile: arrayref');
    is(scalar @$profile, 2, 'profile: columns and rows');
    is_deeply([ map { ref } @$profile ], ['Vips::Image', 'Vips::Image'], 'profile: two images');
};

# libvips may add operations with argument types the binding can't convert.
# Every type used by an operation of the installed libvips is converted
# once: input types by setting a sample value, output types by a call that
# returns one. A new type fails here until vp_sv_to_gvalue /
# vp_gvalue_to_sv support it and the tables below have an entry.
my %ARG_TYPES = (input => {}, output => {});    # direction => { type => "operation.argument" }
for my $op (sort { $a->[0] cmp $b->[0] } Vips::Operation::_operations()) {
    my $info = Vips::Operation->introspect($op->[0]);
    for my $dir (qw(input output)) {
        for my $arg (@{ $info->{"${dir}_required"} }, sort keys %{ $info->{"${dir}_optional"} }) {
            $ARG_TYPES{$dir}{ $info->{types}{$arg} } //= "$op->[0].$arg";
        }
    }
}
sub is_enum { my %values = eval { Vips::Operation::_enum_values($_[0]) }; return %values ? \%values : undef }

subtest 'every input argument type converts' => sub {
    my $img = Vips::Image->black(2, 2);
    my %SAMPLE = (
        gint            => 3,
        guint64         => 3,
        gdouble         => 1.5,
        gboolean        => 1,
        gchararray      => 'text',
        VipsImage       => $img,
        VipsSource      => Vips::Source->new_from_memory('bytes'),
        VipsTarget      => Vips::Target->new_to_memory,
        VipsInterpolate => 'bilinear',
        VipsArrayDouble => [1.5, 2],
        VipsArrayInt    => [1, 2],
        VipsArrayImage  => [$img, $img],
        VipsBlob        => "\0\1\2",
    );
    my $types = $ARG_TYPES{input};
    plan tests => scalar keys %$types;

    for my $type (sort keys %$types) {
        my ($op_name, $arg) = split /\./, $types->{$type}, 2;
        my $value = $SAMPLE{$type};
        if (!defined $value and my $values = is_enum($type)) {
            ($value) = sort { $a <=> $b } grep { $_ >= 0 } values %$values;    # a valid value
        }
        if (!defined $value) {
            fail("$type ($op_name.$arg): no sample value");
            next;
        }
        ok(eval { Vips::Operation::_set_input($op_name, $arg, $value); 1 }, "$type ($op_name.$arg)")
            or diag($@);
    }
};

subtest 'every output argument type converts' => sub {
    my $img = Vips::Image->black(4, 4);
    my $tmp = File::Temp->new(SUFFIX => '.v');
    $img->write_to_file($tmp->filename);

    # type => [ code returning the value, expected Perl form ]
    my %CALL = (
        VipsImage        => [ sub { $img->invert },                              'Vips::Image' ],
        gdouble          => [ sub { $img->avg },                                 'number' ],
        gint             => [ sub { $img->max(x => 1)->[1]{x} },                 'number' ],
        gboolean         => [ sub { $img->autorot(flip => 1)->[1]{flip} },       'boolean' ],
        VipsAngle        => [ sub { $img->autorot(angle => 1)->[1]{angle} },     'number' ],
        VipsForeignFlags => [ sub { Vips::Image->vipsload($tmp->filename, flags => 1)->[1]{flags} }, 'number' ],
        VipsArrayDouble  => [ sub { $img->min(size => 2, out_array => 1)->[1]{out_array} }, 'ARRAY' ],
        VipsArrayInt     => [ sub { $img->min(size => 2, x_array => 1)->[1]{x_array} },     'ARRAY' ],
        VipsBlob         => [ sub { Vips::Image->black(2, 2, bands => 3)->cast(VIPS_FORMAT_FLOAT)->radsave_buffer }, 'string' ],
        gchararray       => [ sub { Vips::Image->system('true', log => 1)->{log} },          'string' ],
    );
    my %form = (
        number  => sub { defined $_[0] && !ref $_[0] && $_[0] =~ /^-?\d+(\.\d+)?(e[-+]?\d+)?$/i },
        boolean => sub { defined $_[0] && !ref $_[0] },
        string  => sub { defined $_[0] && !ref $_[0] },
        ARRAY   => sub { ref $_[0] eq 'ARRAY' && @{ $_[0] } && !grep { ref } @{ $_[0] } },
        'Vips::Image' => sub { ref $_[0] eq 'Vips::Image' },
    );
    my $types = $ARG_TYPES{output};
    plan tests => scalar keys %$types;

    for my $type (sort keys %$types) {
        my $call = $CALL{$type};
        if (!$call) {
            fail("$type ($types->{$type}): no call returning it");
            next;
        }
        SKIP: {
            skip "$type: needs a shell command", 1 if $type eq 'gchararray' && $^O eq 'MSWin32';
            my $value = eval { $call->[0]->() };
            ok($form{ $call->[1] }->($value), "$type ($types->{$type}) is a Perl $call->[1]")
                or diag($@ || explain($value));
        }
    }
};

subtest 'argument errors' => sub {
    plan tests => 6;

    eval { $x->resize(2, no_such_option => 1) };
    like($@, qr/Unknown option 'no_such_option' for operation 'resize'/, 'unknown option');

    eval { $x->resize(2, vscale => 1, vscale => 2) };
    like($@, qr/Can't set option vscale twice/, 'duplicate option');

    eval { $x->resize(2, 'vscale') };
    like($@, qr/Odd number of elements/, 'odd number of optional elements');

    eval { $x->resize };
    like($@, qr/^Operation 'resize' needs 1 required argument \(scale\), got 0 at \Q$0\E line/,
        'missing required argument');

    eval { $x->extract_area(0, 0, 100, 100) };
    like($@, qr/^Can't build operation extract_area: .+ at \Q$0\E line \d+/s,
        'libvips error reported at the caller');

    eval { $x->no_such_operation };
    like($@, qr/Can't locate object method "no_such_operation" via package "Vips::Image"/,
        'unknown method');
};

subtest 'flat arguments' => sub {
    plan tests => 9;

    my $pairs = $x->resize(2, kernel => VIPS_KERNEL_NEAREST, vscale => 3);
    my $hash  = $x->resize(2, { kernel => VIPS_KERNEL_NEAREST, vscale => 3 });
    is_deeply([$pairs->width, $pairs->height], [16, 12], 'optional arguments as pairs');
    is_deeply([$hash->width,  $hash->height],  [16, 12], 'optional arguments as a hashref');

    is(Vips::Image->black(3, 2, bands => 2)->bands, 2, 'class call: all required arguments are positional');
    is(Vips::Image->bandjoin([$x, $x])->bands, 2, 'array argument stays an arrayref');
    is_deeply($x->linear([2, 3], [1, 1])->getpoint(3, 0), [7, 10], 'two array arguments');

    eval { Vips::Image->black(3) };
    like($@, qr/^Operation 'black' needs 2 required arguments \(width height\), got 1/,
        'class call with too few arguments');

    eval { $x->resize(2, 3) };
    like($@, qr/^Odd number of elements in optional arguments of 'resize'/,
        'extra positional argument');

    eval { $x->resize(2, [kernel => 1], 2) };
    like($@, qr/^Optional argument name of 'resize' must be a string/, 'reference as an option name');

    my @args = (1);
    $xyz->extract_band(@args);
    is_deeply(\@args, [1], 'caller array unchanged');
};

done_testing();
