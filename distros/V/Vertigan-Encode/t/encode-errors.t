#!/usr/bin/perl
# How mistakes and bad data are treated: misuse croaks at the caller's line, bad
# data is reported once and gives false, decode's error option, :fatal, and what
# each import gives
use strict;
use warnings;
use Test::More;
use Vertigan::Encode qw(:all);
use Vertigan::Logging qw(log_defaults last_error);

my (@got, @perl);
log_defaults(to => sub { push @got, "$_[0]: $_[1]" });
$SIG{__WARN__} = sub { push @perl, @_ };

# Bad data: undef, or an empty list, and one report each time. With the error
# option, the same but the message goes there
sub fails {
	my ($scheme, @cases) = @_;
	my (@is, @want);
	while (my ($data, $why) = splice @cases, 0, 2) {
		@got = ();
		my $r = decode($scheme, $data);
		my @r = decode($scheme, $data);
		my $said = 'before';
		my @quiet = decode($scheme, $data, { error => \$said });
		push @is,   [ $r, scalar(@r), scalar(@quiet), $said, @got ];
		push @want, [ undef, 0, 0, "decode: $why", ("error: decode: $why") x 2 ];
	}
	(my $name = $scheme) =~ s/\n.*//s;
	is_deeply(\@is, \@want, "decode $name: bad data");
}
fails('hex',
	'zz' => 'hex input is not a hexadecimal number',
	'p5' => 'hex input is not a hexadecimal number',
	'0x' => 'hex input is not a hexadecimal number',
	'f' x 17 => 'hex input is larger than 64 bits',
);
fails('base16',
	'6865g6' => 'base16 input has an invalid character at position 5',
	'abc' => 'base16 input has an odd number of digits',
);
fails('base32',
	'MZX1' => 'base32 input has an invalid character at position 4',
	"\x{17f}A" => 'base32 input has an invalid character at position 1',
);
fails('crypt64',
	'ab+d' => 'crypt64 input has an invalid character at position 3',
);
fails('url64',
	'aGVs.bG8' => 'url64 input has an invalid character at position 5',
	'a+/b' => 'url64 input has an invalid character at position 2',
	"aGVs\n" => 'url64 input has an invalid character at position 5',
	'aGVsbG9' => 'url64 input is cut short, or has stray bits at the end',
	'aGVsb' => 'url64 input is cut short, or has stray bits at the end',
);
fails('phc64',
	'a-_b' => 'phc64 input has an invalid character at position 2',
	'aGVsbG9' => 'phc64 input is cut short, or has stray bits at the end',
);
fails('cp1252', "\x{263a}" => q{input can't be decoded as 'cp1252'});
fails("no\nsuch" . 'x' x 60, 'x' => "unknown encoding 'no?such" . 'x' x 33 . "...'");

@got = ();
is_deeply([ encode('hex', "a\nb"), @got, last_error() ], [ q{error: encode: hex needs a number, not 'a?b'}, q{encode: hex needs a number, not 'a?b'} ], 'encode hex: not a number is reported');

# The error option
{
	my $why = 'before';
	is_deeply([ decode('base16', '41', { ERROR => \$why }), $why ], [ 'A', undef ], 'the error option, in any case, is undef when there is none');
	is_deeply([ decode('json', 'null', { error => \$why }), $why ], [ undef, undef ], '  ...so a JSON null is told from bad input');
}

# Mistakes. Each is called from a line of its own, which the message must give
my %croaks = (
	'an unknown scheme'         => [ sub { encode('no-such', 'x') },            qr/encode: unknown encoding 'no-such'/, __LINE__ ],
	'a long unknown scheme'     => [ sub { encode("a\nb" . 'x' x 60, 'x') },    qr/encode: unknown encoding 'a\?bx{37}\.\.\.'/, __LINE__ ],
	'a bad character class'     => [ sub { encode('html', 'x', 'z-a') },        qr/encode: invalid html character class 'z-a': /, __LINE__ ],
	'an unknown csv option'     => [ sub { encode('csv', 'x', { bad => 1 }) },  qr/encode: unknown option 'bad'/, __LINE__ ],
	'a code reference as JSON'  => [ sub { encode('json', [ sub { 1 } ]) },     qr/encode: json cannot represent that data: /, __LINE__ ],
	'two values as JSON'        => [ sub { encode('json', 1, 2) },              qr/encode: json takes one value/, __LINE__ ],
	'a reference to encode'     => [ sub { encode('http', { a => 1 }) },        qr/encode: needs text, not a HASH reference/, __LINE__ ],
	'options it does not take'  => [ sub { encode('http', 'x', { safe => 1 }) }, qr/encode: needs text, not a HASH reference/, __LINE__ ],
	'a reference as a field'    => [ sub { encode('csv', 'x', [1]) },           qr/encode: needs text, not a ARRAY reference/, __LINE__ ],
	'a reference to decode'     => [ sub { decode('html', [1]) },               qr/decode: needs text, not a ARRAY reference/, __LINE__ ],
	'a hash to decode'          => [ sub { decode('http', { a => 1 }, 'x') },   qr/decode: needs text, not a HASH reference/, __LINE__ ],
	'a code reference, encoded' => [ sub { encoded('json', sub { 1 }) },        qr/encoded: needs a string, or a reference to /, __LINE__ ],
	'a code reference, decoded' => [ sub { decoded('html', sub { 1 }) },        qr/decoded: needs a string, or a reference to /, __LINE__ ],
	'a reference to safe'       => [ sub { safe('sql', [1]) },                  qr/safe: needs text, not a ARRAY reference/, __LINE__ ],
	'a reference to erase'      => [ sub { erase('html', {}) },                 qr/erase: needs text, not a HASH reference/, __LINE__ ],
	'a reference to octets'     => [ sub { octets(\'x') },                      qr/octets: needs text, not a SCALAR reference/, __LINE__ ],
	'a reference to split_csv'  => [ sub { split_csv(['x']) },                  qr/split_csv: needs text, not a ARRAY reference/, __LINE__ ],
	'an unknown decode option'  => [ sub { decode('hex', 'ff', { bad => 1 }) }, qr/decode: unknown option 'bad'/, __LINE__ ],
	'a bad error option'        => [ sub { decode('hex', 'ff', { error => 1 }) }, qr/decode: the error option must be a reference to a scalar/, __LINE__ ],
	'an unknown handler'        => [ sub { safe('nope', 'x') },                 qr/safe: unknown handler 'nope'/, __LINE__ ],
	'a bad pattern'             => [ sub { erase('(', 'x') },                   qr/erase: invalid pattern '\(': /, __LINE__ ],
	'an odd list'               => [ sub { lckeys(1, 2, 3) },                   qr/lckeys: needs a hash reference or a list/, __LINE__ ],
);
@got = ();
my %wrong = map { $_ => [] } qw(encode decode safe erase octets split_csv lckeys);
for my $what (sort keys %croaks) {
	my ($code, $re, $line) = @{ $croaks{$what} };
	my $ok = eval { $code->(); 1 };
	my ($function) = "$re" =~ /(\w+?)d?: /;    # encoded with encode, decoded with decode
	my $right = !$ok && $@ =~ /^$re.* at \Q${\ __FILE__}\E line $line\b/s;
	$right = 0 if ($@ =~ /\n./ && !$Carp::Verbose);    # one line, unless the user asks for a backtrace
	push @{ $wrong{$function} }, "$what: " . ($ok ? 'no croak' : $@) unless $right;
}
is_deeply($wrong{$_}, [], "$_ croaks at the caller's line") for (sort keys %wrong);
is_deeply(\@got, [], '  ...and none of them reports anything');

# A handler for exceptions isn't called for what is dealt with here
{
	my @seen;
	local $SIG{__DIE__} = sub { push @seen, @_ };
	decode('json', '{"pw":"hunter2" oops}', { error => \my $why });
	decode('yaml', "pw: hunter2\n\tx: 1\n", { error => \$why });
	decode('cp1252', "\x{263a}", { error => \$why });
	is(scalar(@seen), 0, 'a die handler is not called, nor shown the input');
	eval { encode('json', sub { 1 }) };
	is(scalar(@seen), 1, '  ...but is for a croak');
}

# Imports, and :fatal
sub names { my ($pkg) = @_; no strict 'refs'; return join ' ', sort grep { defined &{"${pkg}::$_"} } keys %{"${pkg}::"} }
{ package Plain; Vertigan::Encode->import; }
{ package Std;   Vertigan::Encode->import(':std'); }
{ package Some;  Vertigan::Encode->import(qw(safe octets)); }
{ package All;   Vertigan::Encode->import(':all'); }
{ package Fatal; Vertigan::Encode->import(':fatal'); }
{ package Both;  Vertigan::Encode->import(qw(decoded safe :fatal)); }
is_deeply([ map { names($_) } qw(Plain Std Fatal Some Both) ], [ ('decode encode') x 3, 'octets safe', 'decoded safe' ], 'what each import gives');
is(names('All'), 'decode decoded encode encoded erase lckeys octets safe split_csv unicode_mode', '  ...and :all');
@got = ();
my $line = __LINE__ + 1;
ok(!eval { Fatal::decode('hex', 'zz'); 1 }, ':fatal croaks for bad data');
like($@, qr/^decode: hex input is not a hexadecimal number at \Q${\ __FILE__}\E line $line\b/, '  ...at the caller, with the reason');
ok(!eval { Both::decoded('hex', [ 'z', 'z' ]); 1 }, '  ...and in decoded');
is_deeply([ eval { Fatal::decode('hex', 'zz', { error => \my $why }); 'lived' }, @got ], [ 'lived' ], '  ...not with the error option, and nothing is logged');
is(Fatal::decode('hex', 'ff'), 255, '  ...and good data is as usual');
is_deeply(\@perl, [], 'Perl gave no warnings');
done_testing;
