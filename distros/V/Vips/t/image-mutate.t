use strict;
use warnings;
use Scalar::Util qw(refaddr);
use Test::More;

use Vips::Image;

# Images are shared (libvips operation cache, several Perl variables), so
# nothing may change an image in place.

subtest 'draw operations return a changed copy' => sub {
    plan tests => 6;

    my $base = Vips::Image->black(10, 10);
    my $drawn = $base->draw_circle(255, 5, 5, 3, fill => 1);

    isa_ok($drawn, 'Vips::Image', 'draw_circle returns an image');
    ok(!$drawn->isa('Vips::MutableImage'), 'an ordinary image');
    is_deeply($drawn->getpoint(5, 5), [255], 'circle drawn on the result');
    is_deeply($base->getpoint(5, 5), [0], 'source image unchanged');
    is_deeply(Vips::Image->black(10, 10)->getpoint(5, 5), [0],
        'cached black image unchanged');

    my $twice = $drawn->draw_rect(100, 0, 0, 2, 2, fill => 1);
    is_deeply([ @{ $twice->getpoint(1, 1) }, @{ $drawn->getpoint(1, 1) } ], [100, 0],
        'chained draw leaves the previous result unchanged');
};

subtest 'draw on a memory image does not change it' => sub {
    plan tests => 2;

    my $mem = Vips::Image->black(10, 10)->copy_memory;
    my $drawn = $mem->draw_rect(9, 0, 0, 3, 3, fill => 1);
    is_deeply($drawn->getpoint(1, 1), [9], 'drawn');
    is_deeply($mem->getpoint(1, 1), [0], 'memory image unchanged');
};

subtest 'mutate' => sub {
    plan tests => 9;

    my $base = Vips::Image->black(10, 10);
    my $inside;
    my $result = $base->mutate(sub {
        my ($m) = @_;
        $inside = refaddr($m);
        isa_ok($m, 'Vips::MutableImage', 'callback gets a mutable image');
        my $r = $m->draw_line(200, 0, 0, 9, 9);
        is(refaddr($r), refaddr($m), 'draw inside mutate changes the image in place');
        $m->draw_rect(50, 6, 0, 2, 2, fill => 1)->set('drawn', 1);
    });

    isa_ok($result, 'Vips::Image', 'mutate returns an image');
    ok(!$result->isa('Vips::MutableImage'), 'result is not mutable');
    is(refaddr($result), $inside, 'result is the image changed in the callback');
    is_deeply($result->getpoint(4, 4), [200], 'line drawn');
    is_deeply($result->getpoint(7, 1), [50], 'rect drawn');
    is($result->get('drawn'), 1, 'metadata set');
    is_deeply($base->getpoint(4, 4), [0], 'source unchanged');
};

subtest 'mutate results are independent' => sub {
    plan tests => 2;

    my $base = Vips::Image->black(4, 4);
    my $a = $base->mutate(sub { $_[0]->set('name', 'a') });
    my $b = $base->mutate(sub { $_[0]->set('name', 'b') });
    is($a->get('name'), 'a', 'first');
    is($b->get('name'), 'b', 'second');
};

subtest 'images are read-only outside mutate' => sub {
    plan tests => 5;

    my $img = Vips::Image->black(4, 4);
    for my $method (qw(set set_type remove)) {
        eval { $img->$method('x', 1) };
        like($@, qr/^$method: images can't be changed in place, use \$image->mutate.* at \Q$0\E line/,
            "$method croaks");
    }

    my $kept;
    $img->mutate(sub { $kept = shift });
    eval { $kept->set('x', 1) };
    like($@, qr/images can't be changed in place/, 'mutable image kept after mutate is read-only');

    eval { Vips::Image->black(4, 4)->set('x', 1) };
    ok($@, 'cached image can not be changed');
};

subtest 'errors' => sub {
    plan tests => 3;

    my $img = Vips::Image->black(4, 4);
    eval { $img->mutate(sub { die "inner\n" }) };
    is($@, "inner\n", 'exception from the callback is passed through');

    eval { $img->mutate('not code') };
    like($@, qr/argument must be a code reference/, 'code ref required');

    eval { Vips::Image->draw_circle([1, 2], 255, 1, 1, 1) };
    like($@, qr/Argument 'image' of 'draw_circle' must be an image/, 'draw needs an image');
};

done_testing();
