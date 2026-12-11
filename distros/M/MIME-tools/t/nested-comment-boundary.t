use strict;
use warnings;
use Test::More tests => 17;

use MIME::Head;

sub ct {
    return MIME::Head->new(["Content-Type: multipart/mixed$_[0]\n"]);
}

ok(ct('; boundary((c))="AAA"; boundary="BBB"')->ambiguous_content(),
   'Duplicate boundary behind a nested comment is ambiguous');
ok(ct('; boundary(\))="AAA"; boundary="BBB"')->ambiguous_content(),
   'Duplicate boundary behind a quoted-pair comment is ambiguous');
ok(ct('; (; boundary="AAA";) boundary="BBB"')->ambiguous_content(),
   'Boundary inside a comment is ambiguous');
ok(ct('; boundary(;)="BBB"')->ambiguous_content(),
   'Comment holding ";" in a parameter is ambiguous');
ok(ct(' (; boundary="BBB"; y=");boundary="AAA"')->ambiguous_content(),
   'Comment holding ";" after the type is ambiguous');
ok(ct('(; boundary="BBB"; y=");boundary="AAA"')->ambiguous_content(),
   'Comment holding ";" glued to the type is ambiguous');
ok(ct('; x=1 (; boundary="BBB"; y=");boundary="AAA"')->ambiguous_content(),
   'Comment holding ";" after a value is ambiguous');
ok(!ct('; charset="x" (x); (made by x) boundary="BBB"')->ambiguous_content(),
   'Comments without ";" or \'"\' are not ambiguous');
ok(ct('; charset="x" (x); (made by x=1) boundary="BBB"')->ambiguous_content(),
   'Comments holding "=" are ambiguous');
my $head = ct('; boundary(c)="AAA"');
ok(!$head->ambiguous_content(), 'Single boundary after a comment is not ambiguous');
is($head->multipart_boundary(), 'AAA', '... and is parsed');

ok(!ct('; boundary="BBB" (made by X)')->ambiguous_content(),
   'Comment after a quoted boundary value is not ambiguous');
ok(!ct('; boundary="BBB" ; charset=x')->ambiguous_content(),
   'Whitespace before ";" after a quoted boundary value is not ambiguous');
ok(!ct('; boundary=BBB (made by X); charset=x')->ambiguous_content(),
   'Comment after an unquoted boundary value is not ambiguous');
ok(ct('; boundary="BBB"=evil; charset=x')->ambiguous_content(),
   'Junk glued to a boundary value is ambiguous');
ok(ct('; boundary="BBB" junk; charset=x')->ambiguous_content(),
   'Junk after a boundary value is ambiguous');
ok(ct('; boundary="BBB" (made by; X); charset=x')->ambiguous_content(),
   'Comment holding ";" after a boundary value is ambiguous');
