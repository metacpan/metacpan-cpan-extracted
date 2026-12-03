use strict;
use warnings;
use Test::More;

use Vips::Image;
use Vips::Const qw(:format);

my $img = Vips::Image->black(8, 8);

# Run $code on one line and return ($@, that line).
sub fails {
    my ($code) = @_;
    my $line = (caller)[2];
    eval { $code->() };
    return ($@, $line);
}

sub error_ok {
    my ($error, $line, $message, $detail, $name) = @_;
    subtest $name => sub {
        plan tests => 6;
        isa_ok($error, 'Vips::Error');
        like($error->message, $message, 'message');
        if (defined $detail) {
            like($error->detail, $detail, 'detail');
        } else {
            is($error->detail, '', 'no detail');
        }
        is($error->file, $0, 'file is the caller');
        is($error->line, $line, 'line is the caller');
        like("$error", qr/\Q@{[ $error->message ]}\E.* at \Q$0\E line $line\.\n\z/s, 'string form');
    };
}

error_ok(fails(sub { $img->get('no-such-field') }),
    qr/^Can't get metadata field 'no-such-field'$/, qr/\S/,    # detail: libvips text, wording varies
    'XS error with libvips detail');

error_ok(fails(sub { $img->extract_area(0, 0, 100, 100) }),
    qr/^Can't build operation extract_area$/, qr/\S/,
    'operation build failure');

error_ok(fails(sub { $img->resize }),
    qr/^Operation 'resize' needs 1 required argument \(scale\), got 0$/, undef,
    'missing required argument (Perl)');

error_ok(fails(sub { $img->flip(99) }),
    qr/^Invalid value 99 for argument 'direction'/, undef,
    'invalid enum (XS, called deep inside the binding)');

error_ok(fails(sub { Vips::Image::width('not an image') }),
    qr/^Argument 'self' of 'width' must be a Vips::Image$/, undef,
    'wrong object type (typemap)');

error_ok(fails(sub { Vips::Image->new_from_buffer('garbage', '') }),
    qr/^Can't find loader for buffer$/, qr/\S/,
    'loader lookup');

error_ok(fails(sub { $img + 'abc' }),
    qr/^Argument 'b': element 0 is not a number$/, undef,
    'error inside an overloaded operator');

error_ok(fails(sub { $img->new_from_image('abc') }),
    qr/element 0 is not a number/, undef,
    'error several calls deep in Vips::Image code');

error_ok(fails(sub { Vips::Source->new_from_callbacks(seek => sub { 0 }) }),
    qr/'read' callback is required/, undef,
    'Vips::Source argument check');

error_ok(fails(sub { $img->mutate(sub { $_[0]->set_type('nonsense', 'x', 1) }) }),
    qr/^Unknown metadata type 'nonsense'/, undef,
    'error inside a mutate callback points at the callback');

subtest 'construction and string form' => sub {
    plan tests => 4;
    my $e = Vips::Error->new(message => 'Something failed', detail => 'libvips text',
        file => 'x.pl', line => 3);
    is("$e", "Something failed: libvips text at x.pl line 3.\n", 'with detail');
    $e = Vips::Error->new(message => 'Something failed', file => 'x.pl', line => 3);
    is("$e", "Something failed at x.pl line 3.\n", 'without detail');
    ok($e, 'true in boolean context');

    my $line = __LINE__; eval { Vips::Error->throw('Thrown', 'detail') };
    is($@->line, $line, 'throw records the caller');
};

subtest 'user exceptions pass through unchanged' => sub {
    plan tests => 2;
    eval { $img->mutate(sub { die { code => 42 } }) };
    is_deeply($@, { code => 42 }, 'non-Vips exception from mutate');
    eval { $img->mutate(sub { die "plain\n" }) };
    is($@, "plain\n", 'string exception from mutate');
};

done_testing();
