use FindBin;
use lib "$FindBin::Bin/lib";
use Test2AndUtils;
use Scalar::Util 'refaddr';
use Crypt::SecretBuffer qw( secret );

# Regression: methods which modify a buffer read freed (or already-overwritten) memory when
# one of the arguments was that same buffer, or a Span of it.

sub content { $_[0]->unmask_to(sub { $_[0] }) }

# 64 bytes, so that appending to itself must reallocate the buffer
my $orig= join '', map chr(65 + $_ % 26), 0..63;

subtest append_self => sub {
   my $buf= secret($orig);
   $buf->append($buf);
   is( content($buf), $orig x 2, 'append(self)' );

   $buf= secret($orig);
   $buf->append($buf->span(0, 3), '-', $buf);
   is( content($buf), $orig . 'ABC-' . $orig, 'append(span of self, str, self)' );
};

subtest assign_self => sub {
   my $buf= secret($orig);
   $buf->assign($buf);
   is( content($buf), $orig, 'assign(self)' );

   $buf= secret($orig);
   $buf->assign('xyz', $buf);
   is( content($buf), 'xyz' . $orig, 'assign(str, self)' );

   $buf= secret($orig);
   $buf->assign($buf->span(10, 3), $buf->span(0, 3));
   is( content($buf), 'KLMABC', 'assign(span of self, span of self)' );
};

subtest splice_self => sub {
   my $buf= secret($orig);
   $buf->splice(0, 0, $buf);
   is( content($buf), $orig x 2, 'splice(0, 0, self)' );

   $buf= secret($orig);
   $buf->splice(1, 2, $buf->span(4, 5));
   is( content($buf), 'A' . 'EFGHI' . substr($orig, 3), 'splice with span of self' );

   $buf= secret($orig);
   $buf->substr(0, 1, $buf->span(-2));
   is( content($buf), 'KL' . substr($orig, 1), 'substr replacement from span of self' );
};

subtest append_lenprefixed_self => sub {
   my $buf= secret($orig);
   my $expected= $orig . pack('w/a*', $orig) . pack('w/a*', $orig);
   $buf->append_lenprefixed($buf, $buf);
   ok( content($buf) eq $expected, 'append_lenprefixed(self, self)' )
      or note escape_nonprintable(content($buf));
};

# Ensure that arguments with "get" magic, like substr() results or tied scalars,
# get fetched properly.
subtest append_scalar_get_magic => sub {
   my $str= 'abcdef';
   my $buf= secret;
   $buf->append(substr($str, 1, 3));
   is( content($buf), 'bcd', 'append(substr(...))' );
   is( $buf->memcmp(substr($str, 1, 3)), 0, 'memcmp(substr(...))' );
   $buf->append(\substr($str, 4));
   is( content($buf), 'bcdef', 'append(\substr(...))' );

   { package Local::TiedScalar;
     sub TIESCALAR { my ($class, $val)= @_; bless \$val, $class }
     sub FETCH { ${$_[0]} }
   }
   tie my $tied, 'Local::TiedScalar', 'xyz';
   $buf= secret;
   $buf->append($tied);
   is( content($buf), 'xyz', 'append(tied scalar)' );
   $buf->splice(0, 1, $tied);
   is( content($buf), 'xyzyz', 'splice with tied scalar' );
};

# ---------------------------------------------------------------------------------------------
# append / assign

subtest append_basics => sub {
   my $buf= secret;
   is( refaddr($buf->append('a')), refaddr($buf), 'append returns the buffer' );
   is( content($buf->append), 'a', 'no arguments appends nothing' );
   is( content($buf->append('')), 'a', 'empty string' );
   is( content($buf->append(undef)), 'a', 'undef is an empty string' );
   is( content($buf->append('b', '', undef, 'c')), 'abc', 'several arguments, some empty' );
   is( content($buf->append(123, 4.5)), 'abc1234.5', 'numbers are stringified' );
   is( content($buf->append('x')->append('y')), 'abc1234.5xy', 'chained' );

   # bytes that are special to C strings or to text encodings
   my $binary= join '', map chr, 0..255;
   $buf= secret;
   $buf->append($binary, "\0", "\0\0");
   ok( content($buf) eq $binary . "\0\0\0", 'all byte values, and NULs' );
   is( $buf->length, 259, 'length counts NULs' );
};

subtest append_argument_types => sub {
   my $src= secret('0123456789');
   my $buf= secret;
   $buf->append($src);
   is( content($buf), '0123456789', 'SecretBuffer' );
   is( content($src), '0123456789', 'source is unchanged' );

   $buf= secret;
   $buf->append($src->span(2, 3), $src->span(-2), $src->span(4, 0));
   is( content($buf), '23489', 'Spans, including an empty one' );

   $buf= secret;
   $buf->append(\'ref', \$src, \$src->span(0, 1), \undef);
   is( content($buf), 'ref01234567890', 'refs to scalar, SecretBuffer, Span and undef' );

   # A Span with an encoding still supplies its raw bytes
   my $utf16= secret("a\0b\0");
   $buf= secret;
   $buf->append($utf16->span(encoding => 'UTF-16LE'));
   is( escape_nonprintable(content($buf)), 'a\x00b\x00', 'Span with encoding is copied as bytes' );

   # An object with overloaded stringification is not a SecretBuffer, so it is stringified
   { package Local::Stringy; use overload '""' => sub { 'stringy' }; }
   $buf= secret;
   $buf->append(bless {}, 'Local::Stringy');
   is( content($buf), 'stringy', 'object with overloaded stringification' );

   # A SecretBuffer is never stringified, so its mask does not end up in the data
   $buf= secret;
   $buf->append(secret('hidden'));
   is( content($buf), 'hidden', 'SecretBuffer contributes its content, not "[REDACTED]"' );
};

subtest append_character_strings => sub {
   # Characters 128..255 are appended as single bytes whether or not perl stored them as UTF-8
   my $latin1= "caf\xE9";
   my $upgraded= $latin1;
   utf8::upgrade($upgraded);
   my $buf= secret;
   $buf->append($latin1, $upgraded);
   is( escape_nonprintable(content($buf)), 'caf\xE9caf\xE9', 'upgraded string gives the same bytes' );
   # (perl may downgrade the argument's storage in place, but its value must not change)
   ok( $upgraded eq $latin1, 'argument still has the same value' );

   # Characters above 255 have no byte representation
   $buf= secret('keep');
   like( dies { $buf->append('ok', "wide \x{263A}") }, qr/Wide character/, 'wide character dies' );
   is( content($buf), 'keep', 'buffer unchanged, even though an earlier argument was valid' );
   like( dies { $buf->assign("\x{100}") }, qr/Wide character/, 'assign of wide character dies' );
   is( content($buf), 'keep', 'buffer unchanged by failed assign' );
};

subtest append_invalid_arguments => sub {
   # Anything whose only string form is perl's default, like "HASH(0x1234)", is rejected
   { package Local::Plain; sub new { bless {}, shift } }
   { package Local::StringyBase; use overload '""' => sub { 'inherited' }; }
   { package Local::StringyChild; our @ISA= ('Local::StringyBase'); }
   { package Local::Numeric; use overload '0+' => sub { 42 }, fallback => 1; }
   my $buf= secret('keep');
   for ([ arrayref => [ 1, 2 ] ], [ hashref => { a => 1 } ], [ coderef => sub { 1 } ],
        [ 'ref to ref' => \\'x' ], [ 'ref to arrayref' => \[ 1 ] ],
        [ glob => *STDOUT ], [ globref => \*STDOUT ], [ 'IO::Handle' => \*STDOUT{IO} ],
        [ 'object without overloading' => Local::Plain->new ],
        [ 'ref to object without overloading' => \Local::Plain->new ],
        [ 'object overloading only numification' => bless({}, 'Local::Numeric') ],
        [ regexp => qr/x/ ],
   ) {
      my ($name, $arg)= @$_;
      like( dies { $buf->append($arg) }, qr/Expected a string/, "$name dies" );
      like( dies { $buf->splice(0, 0, $arg) }, qr/Expected a string/, "$name dies in splice" );
      like( dies { $buf->memcmp($arg) }, qr/Expected a string/, "$name dies in memcmp" );
   }
   is( content($buf), 'keep', 'buffer unchanged' );

   # but an object which overloads stringification is a string, whatever it is underneath
   is( content(secret->append(bless [], 'Local::StringyBase')), 'inherited', 'overloaded arrayref object' );
   is( content(secret->append(bless {}, 'Local::StringyChild')), 'inherited', 'inherited overloading' );
   is( content(secret->append(\bless({}, 'Local::StringyChild'))), 'inherited', 'ref to overloaded object' );
   is( content($buf), 'keep', 'buffer unchanged' );

   # A Span whose buffer has since shrunk no longer describes valid bytes
   my $src= secret('0123456789');
   my $span= $src->span(5, 5);
   $src->length(7);
   like( dies { $buf->append($span) }, qr/invalid range/, 'Span beyond the end of its buffer dies' );
   $src->length(10);
   is( escape_nonprintable(content($buf->append($span))), 'keep56\x00\x00\x00',
      'and works again once the buffer is long enough, reading the wiped bytes' );
};

subtest append_many_and_large => sub {
   # more arguments than fit in the on-stack array of ranges
   my @parts= map sprintf('%03d,', $_), 1..100;
   my $buf= secret('>');
   $buf->append(@parts);
   is( content($buf), '>' . join('', @parts), '100 arguments' );

   # with some of them referring to the destination
   $buf= secret('ab');
   $buf->append((map +($_ % 10? "$_" : $buf), 1..40));
   is( content($buf), 'ab' . join('', map +($_ % 10? "$_" : 'ab'), 1..40), '40 arguments, 4 of them the buffer itself' );

   # growth across many reallocations keeps the earlier content
   $buf= secret;
   my $expect= '';
   for my $i (1..200) {
      my $chunk= chr(33 + $i % 90) x ($i % 37);
      $buf->append($chunk);
      $expect .= $chunk;
   }
   ok( content($buf) eq $expect, 'content preserved through 200 appends' );
   is( $buf->length, length $expect, 'length' );

   my $big= 'x' x 1_000_000;
   $buf= secret('<');
   $buf->append($big, '>');
   is( $buf->length, 1_000_002, 'one megabyte' );
   ok( content($buf) eq "<$big>", 'content' );
};

subtest append_to_new_object => sub {
   # append and assign create the buffer for a blessed hash that doesn't have one yet,
   # which is how a subclass constructor can work
   my $obj= bless {}, 'Crypt::SecretBuffer';
   $obj->append('xy');
   is( content($obj), 'xy', 'append' );
   $obj= bless {}, 'Crypt::SecretBuffer';
   $obj->assign('z');
   is( content($obj), 'z', 'assign' );
};

subtest assign => sub {
   my $buf= secret('original');
   is( refaddr($buf->assign('new')), refaddr($buf), 'assign returns the buffer' );
   is( content($buf), 'new', 'replaced with shorter' );
   is( content($buf->assign('a', secret('b'), \'c')), 'abc', 'several arguments' );
   is( content($buf->assign('a much longer value than before')), 'a much longer value than before', 'replaced with longer' );
   is( $buf->assign->length, 0, 'no arguments empties the buffer' );
   is( $buf->assign(undef)->length, 0, 'undef empties the buffer' );

   # shrinking must wipe what is no longer part of the value
   $buf= secret('0123456789');
   $buf->assign('ab');
   $buf->length(10);
   is( escape_nonprintable(content($buf)), 'ab' . '\x00' x 8, 'bytes beyond the new value were wiped' );
};

# ---------------------------------------------------------------------------------------------
# splice

subtest splice_offsets => sub {
   # [ offset, length, expected result of splicing 'XY' into 'abcdef' ]
   my @tests= (
      [  0,   0, 'XYabcdef', 'insert at start' ],
      [  2,   0, 'abXYcdef', 'insert in middle' ],
      [  6,   0, 'abcdefXY', 'insert at end' ],
      [ 99,   0, 'abcdefXY', 'offset beyond end is clamped to the end' ],
      [ -1,   0, 'abcdeXYf', 'negative offset counts from the end' ],
      [ -6,   0, 'XYabcdef', 'negative offset reaching the start' ],
      [ -99,  0, 'XYabcdef', 'negative offset beyond start is clamped to the start' ],
      [  0,   2, 'XYcdef',   'replace same length at start' ],
      [  2,   2, 'abXYef',   'replace same length in middle' ],
      [  4,   2, 'abcdXY',   'replace same length at end' ],
      [  1,   1, 'aXYcdef',  'replace shorter with longer' ],
      [  1,   4, 'aXYf',     'replace longer with shorter' ],
      [  0,   6, 'XY',       'replace everything' ],
      [  0,  99, 'XY',       'length beyond end is clamped' ],
      [  3,  99, 'abcXY',    'length beyond end from the middle' ],
      [  6,   5, 'abcdefXY', 'length at the very end is clamped to 0' ],
      [  2,  -1, 'abXYf',    'negative length leaves that many at the end' ],
      [  0,  -6, 'XYabcdef', 'negative length leaving everything' ],
      [  2, -99, 'abXYcdef', 'negative length beyond the offset is clamped to 0' ],
      [ -2,   1, 'abcdXYf',  'negative offset with length' ],
      [ -3,  -1, 'abcXYf',   'negative offset and negative length' ],
   );
   for (@tests) {
      my ($ofs, $len, $expected, $name)= @$_;
      my $buf= secret('abcdef');
      $buf->splice($ofs, $len, 'XY');
      is( content($buf), $expected, "splice($ofs, $len): $name" );
      # 4-argument substr must behave the same
      $buf= secret('abcdef');
      $buf->substr($ofs, $len, 'XY');
      is( content($buf), $expected, "substr($ofs, $len): $name" );
   }
};

subtest splice_basics => sub {
   my $buf= secret('abcdef');
   is( refaddr($buf->splice(0, 1, 'A')), refaddr($buf), 'splice returns the buffer' );
   is( content($buf->splice(1, 1, 'B')->splice(2, 1, 'C')), 'ABCdef', 'chained' );
   is( content($buf->splice(3, 3, '')), 'ABC', 'empty replacement deletes' );
   is( content($buf->splice(0, 1, undef)), 'BC', 'undef replacement deletes' );
   is( content($buf->splice(0, 0, '')), 'BC', 'empty replacement of nothing is a no-op' );
   is( content($buf->splice(0, 99, '')), '', 'delete everything' );
   is( content($buf->splice(0, 0, 'x')), 'x', 'insert into an empty buffer' );
   is( content(secret->splice(-5, 5, 'y')), 'y', 'any offset into an empty buffer' );
   is( content(secret->splice(5, 5, '')), '', 'nothing into an empty buffer' );

   like( dies { $buf->splice(0, 0) }, qr/Usage/, 'replacement is required' );
   like( dies { $buf->splice(0) }, qr/Usage/, 'length is required' );
};

subtest splice_replacement_types => sub {
   my $src= secret('0123456789');
   my $buf= secret('abcdef');
   is( content($buf->splice(1, 1, $src)), 'a0123456789cdef', 'SecretBuffer' );
   is( content($buf->splice(1, 10, $src->span(8))), 'a89cdef', 'Span' );
   is( content($buf->splice(1, 2, \'--')), 'a--cdef', 'scalar-ref' );
   is( content($buf->splice(1, 2, 42)), 'a42cdef', 'number' );
   is( escape_nonprintable(content($buf->splice(1, 2, "\0\xFF"))), 'a\x00\xFFcdef', 'binary bytes' );
   is( content($src), '0123456789', 'source is unchanged' );

   $buf= secret('keep');
   like( dies { $buf->splice(1, 2, "\x{263A}") }, qr/Wide character/, 'wide character dies' );
   is( content($buf), 'keep', 'buffer unchanged' );
};

subtest splice_wipes_and_grows => sub {
   # Shrinking moves the tail down, and the vacated bytes must be wiped
   my $buf= secret('0123456789');
   $buf->splice(2, 6, 'x');
   is( content($buf), '01x89', 'shrunk' );
   $buf->length(10);
   is( escape_nonprintable(content($buf)), '01x89' . '\x00' x 5, 'vacated bytes were wiped' );

   # Growing far beyond the capacity must keep both the head and the tail
   $buf= secret('head-tail');
   my $big= 'm' x 100_000;
   $buf->splice(5, 0, $big);
   is( $buf->length, 100_009, 'grown' );
   ok( content($buf) eq "head-${big}tail", 'head and tail preserved around a large insert' );
   $buf->splice(5, 100_000, '');
   is( content($buf), 'head-tail', 'and removed again' );

   # Repeated inserts at the front, which move the whole content each time
   $buf= secret;
   $buf->splice(0, 0, $_) for 'a'..'z';
   is( content($buf), join('', reverse 'a'..'z'), '26 inserts at the start' );

   # Overlapping moves in both directions within one buffer
   $buf= secret('0123456789');
   $buf->splice(0, 1, $buf->span(1));  # replace 1 byte with the 9 that follow it
   is( content($buf), '123456789123456789', 'replacement overlapping the bytes being moved up' );
   $buf->splice(1, 16, $buf->span(0, 2));
   is( content($buf), '1129', 'replacement overlapping the bytes being moved down' );
};

subtest substr_with_replacement => sub {
   my $buf= secret('abcdef');
   my $old= $buf->substr(1, 2, 'XYZ');
   is( content($old), 'bc', 'returns the bytes that were replaced' );
   is( content($buf), 'aXYZdef', 'buffer was modified' );

   # the returned buffer is independent of the original
   $buf->assign('gone');
   is( content($old), 'bc', 'returned buffer is a copy' );

   # in void context it only modifies
   $buf= secret('abcdef');
   $buf->substr(-1, 1, '!');
   is( content($buf), 'abcde!', 'void context' );

   $old= $buf->substr(2, 0, '--');
   is( $old->length, 0, 'inserting returns an empty buffer' );
   is( content($buf), 'ab--cde!', 'inserted' );
};

done_testing;
