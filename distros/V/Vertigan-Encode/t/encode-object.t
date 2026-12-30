#!/usr/bin/perl
# The object, its methods and chains, and the functions encoded and decoded
use strict;
use warnings;
use Test::More;
use Vertigan::Encode qw(:all);
use Vertigan::Logging qw(log_defaults);
my @got;
log_defaults(to => sub { push @got, "$_[0]: $_[1]" });
sub obj { return Vertigan::Encode->new(@_) }

# What it holds
my $str = 'a<b>';
my @arr = ('a', '<', undef, 3);
my ($s, $r, $a) = (obj($str), obj(\$str), obj(\@arr));
($str, @arr) = ('new', 'x', 'y');
is_deeply([ $s->value, $r->value, $a->value ], [ 'a<b>', 'a<b>', [ 'x', 'y' ] ], 'a string is copied, and an array held by reference');
is_deeply([ obj(obj('x'))->value, $s->new('y')->value, obj()->value ], [ 'x', 'y', undef ], 'new from an object, by an object, and from nothing');
is("$s" . ($s eq 'a<b>'), 'a<b>1', 'in a string it is its value');
is(join('', map { obj($_) ? 1 : 0 } '', 0, undef, 'x'), '1111', '  ...and it is true whatever it holds');
is_deeply([ map { eval { obj($_); 'lived' } } sub { 1 }, \\'x' ], [], 'new refuses any other reference');
{ package Str; use overload '""' => sub { 'x y' }, fallback => 1; }
is(obj(bless {}, 'Str')->encoded('http')->value, 'x%20y', 'another object that is a string');
is_deeply([ grep { Vertigan::Encode->can($_) } qw(croak carp confess error warning) ], [], 'it has no methods that are not its own');

# Methods and chains
is(obj("caf\x{e9}")->encoded('utf8')->encoded('base64', '')->value, 'Y2Fmw6k=', 'a chain');
is($s->encode('html')->decode('html')->value, 'a<b>', 'encode and decode are names for them too');
is_deeply(obj('eyJhIjpbMV19')->decoded('base64')->decoded('json')->value, { a => [1] }, 'a structure at the end');
is_deeply(obj('a,"b,c"')->split_csv->value, [ 'a', 'b,c' ], 'split_csv gives an array');
is(obj('a,"b,c"')->decoded('csv')->encoded('csv')->value, 'a,"b,c"', '  ...as decoded csv does, and csv a line');
is(obj("<script>x</script><b>Hi</b>\n there")->erase('scripts')->erase('html')->erase('squeeze')->safe('shell')->value, q{'Hi there'}, 'erase and safe');
is(obj("\x{263a}")->octets->encoded('base16')->value, 'e298ba', 'octets');
is_deeply([ obj({ AB => 1 })->lckeys->value, obj([ AB => 1 ])->lckeys->value, obj('x')->lckeys(CD => 2)->value ], [ { ab => 1 }, { ab => 1 }, { cd => 2 } ], 'lckeys');
is_deeply([ $s->unicode_mode, $s->unicode_mode(1), unicode_mode(0) ], [ 0, 0, 1 ], 'unicode_mode is the program\'s');
is(scalar(my @one = $s->encoded('utf8')), 1, 'one object in list context');
{ package Sub; our @ISA = ('Vertigan::Encode'); }
isa_ok(Sub->new('a')->octets, 'Sub', 'what a subclass gives');

# A step that fails
my $bad = obj('zz')->decoded('hex')->encoded('base64')->safe('log');
is_deeply(\@got, [ 'error: decode: hex input is not a hexadecimal number' ], 'a failed step is reported once');
is_deeply([ $bad->value, "$bad", $bad ? 1 : 0 ], [ undef, '', 0 ], '  ...and ends the chain, with a false object');
is_deeply([ (encoded('json', $bad)), (encode('json', $bad)), (decode('base64', $bad)) ], [], '  ...which gives nothing when it is the data');
my $why;
is_deeply([ obj('{')->decoded('json', { error => \$why })->value, $why =~ /^decode: cannot parse json/ ? 1 : 0, scalar @got ], [ undef, 1, 1 ], 'the error option in a chain');

# encoded and decoded
is_deeply([ encoded('html', 'a<'), encoded('html', \'a<'), encoded('html', [ 'a', '<' ]), encoded('html', obj('a<')) ], [ ('a&lt;') x 4 ], 'encoded, of each kind of value');
is_deeply([ encoded('base64', [ 'a<', 'b>' ], ''), encoded('json', [1]), scalar(encoded('csv', [ 'a', 'b,c' ])) ], [ 'YTxiPg==', '[1]', 'a,"b,c"' ], '  ...with an array, and further arguments');
is_deeply([ encoded('csv', [ '=1', 'b,c' ], { safe => 1 }) ], [ q{'=1}, '"b,c"' ], '  ...csv fields in list context, with options');
is_deeply([ decoded('http', \'a%20b'), decoded('json', [ '[1', ',2]' ]) ], [ 'a b', [ 1, 2 ] ], 'decoded');
is_deeply([ encode('http', obj('a b')), encode('json', obj([1])), decode('hex', obj('ff')), safe('log', obj("a\n")), erase('x', obj([ 'ax', 'b' ])) ], [ 'a%20b', '[1]', 255, 'a?', 'ab' ], 'an object as the data of the other functions');
is(ref(\encoded('html', 'x')), 'SCALAR', 'they give plain results');

# Structures where text is needed
my $h = obj({ a => 1 });
my %croaks = (
	'a hash encoded as text'  => sub { $h->encoded('html') },
	'a hash as csv'           => sub { $h->encoded('csv') },
	'a hash decoded'          => sub { $h->decoded('json') },
	'a hash made safe'        => sub { $h->safe('log') },
	'a hash in an array'      => sub { obj([ 'a', {} ])->encoded('http') },
	'an array object to encode' => sub { encode('http', obj([1])) },
	'lckeys of a string'      => sub { obj('x')->lckeys },
);
is_deeply([ grep { eval { $croaks{$_}->(); 1 } || $@ !~ /^[a-z]+: needs / } sort keys %croaks ], [], 'structures croak where text is needed');
done_testing;
