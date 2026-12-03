use strict;
use warnings;
use Test::More;

use Vips::Image;
use Vips::Const qw(:kernel);

# Vips::Operation: introspection data used by call(), and the low-level
# call() itself (Vips::Image methods are built on it, see
# operation-types.t for argument conversion).

my $x = Vips::Image->xyz(8, 4)->extract_band(0);

subtest 'introspect' => sub {
    plan tests => 9;

    my $resize = Vips::Operation->introspect('resize');
    is(Vips::Operation->introspect('resize'), $resize, 'cached per operation name');
    is_deeply($resize->{input_required}, ['in', 'scale'], 'required inputs in call order');
    is_deeply($resize->{output_required}, ['out'], 'required outputs');
    ok($resize->{input_optional}{kernel} && $resize->{input_optional}{vscale}, 'optional inputs');
    is_deeply($resize->{types}, { %{ $resize->{types} }, in => 'VipsImage', scale => 'gdouble', kernel => 'VipsKernel' },
        'GType names of the arguments');
    is_deeply($resize->{image_args}, { in => 1 }, 'image arguments (numbers there become images)');

    my $join = Vips::Operation->introspect('bandjoin');
    is_deeply($join->{image_args}, { in => 1 }, 'VipsArrayImage is an image argument');

    my $max = Vips::Operation->introspect('max');
    ok($max->{output_optional}{x} && $max->{output_optional}{'x-array'}, 'optional outputs, libvips names');

    my $draw = Vips::Operation->introspect('draw_circle');
    is_deeply([ $draw->{modify}, $draw->{is_modify}, $draw->{output_required} ], [ ['image'], { image => 1 }, [] ],
        'draw operation: the image it draws into, no outputs of its own');
};

subtest 'unknown operation' => sub {
    plan tests => 2;

    eval { Vips::Operation->call('no-such-operation', []) };
    isa_ok($@, 'Vips::Error', 'unknown operation');
    like($@->message, qr/no-such-operation/, 'message names the operation');
};

subtest 'call' => sub {
    plan tests => 8;

    my $out = Vips::Operation->call('resize', [$x, 2], { kernel => VIPS_KERNEL_NEAREST });
    is(ref $out, 'ARRAY', 'arrayref of outputs');
    is($out->[0]->width, 16, 'required output');
    is(Vips::Operation->call('resize', [$x, 2], [vscale => 3])->[0]->height, 12, 'optional arguments as pairs');
    is(Vips::Operation->call('resize', [$x, 2], undef, 'vscale=3')->[0]->height, 12, 'option string');

    my ($max, $opt) = @{ Vips::Operation->call('max', [$x], { x => 1 }) };
    is_deeply([ $max, $opt ], [ 7, { x => 7 } ], 'requested optional output in a hashref');

    is_deeply(Vips::Operation->call('add', [$x, 10])->[0]->getpoint(3, 0), [13], 'number for an image argument');

    eval { Vips::Operation->call('resize', [$x]) };
    like($@, qr/^Invalid required arguments list for 'resize': expected 2 \(in, scale\)/, 'wrong number of required arguments');
    eval { Vips::Operation->call('resize', [$x, undef]) };
    like($@, qr/^Missing 'scale' required argument/, 'undef required argument');
};

done_testing();
