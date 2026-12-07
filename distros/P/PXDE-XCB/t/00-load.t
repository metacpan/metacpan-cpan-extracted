use strict;
use warnings;
use Test::More;
use PXDE::XCB;
is($PXDE::XCB::VERSION, '0.002', 'version');
for my $case (
    [sub { PXDE::XCB->new(display => "bad\0display") }, qr/NUL/],
    [sub { PXDE::XCB->new(display => []) }, qr/string/],
    [sub { PXDE::XCB->new(unknown => 1) }, qr/Unknown/],
    [sub { PXDE::XCB->new(display => 'invalid-display-name') }, qr/Cannot connect/],
    [sub { PXDE::XCB::file_descriptor(bless {}, 'PXDE::XCB') }, qr/Not a PXDE/],
) {
    eval { $case->[0]->() };
    like($@, $case->[1], 'invalid input rejected');
}
done_testing;
