#!/usr/bin/perl
# JSON and YAML: structures both ways, and hostile input. The results are the same
# whichever module does the work; encode-core.t has only the core ones
use strict;
use warnings;
use Test::More;
use Vertigan::Encode qw(:all);
use Vertigan::Logging qw(log_defaults);
my (@got, @perl);
log_defaults(to => sub { push @got, "$_[0]: $_[1]" });
$SIG{__WARN__} = sub { push @perl, @_ };

my $data = { list => [ 1, 'two', { three => 3 } ], empty => {}, text => "caf\x{e9} \x{263a}" };

# JSON
is_deeply(decode('json', encode('json', $data)), $data, 'json, both ways');
is_deeply([ map { encode('json', $_) } 'text', 42, undef, [], {} ], [ qw("text" 42 null [] {}) ], 'json of single values');
is_deeply([ map { scalar decode('json', $_) } '"a"', '-1.5', 'null', ' [1] ' ], [ 'a', -1.5, undef, [1] ], '  ...and back');
is_deeply(decode('json', '{"a":1,"b":2,"a":3}'), { a => 3, b => 2 }, 'a repeated key: the last value');
is_deeply(decode('json', '[1,', '2]'), [ 1, 2 ], 'json in pieces');

# YAML
is_deeply(scalar decode('yaml', encode('yaml', $data)), $data, 'yaml, both ways');
is(encode('yaml', { name => 'Alice', age => 30 }), "---\nage: 30\nname: Alice\n", 'yaml: the example in the POD');
like(encode('yaml', { t => "caf\x{e9} \x{263a}" }), qr/caf\xc3\xa9 \xe2\x98\xba/, 'yaml gives UTF-8');
is_deeply([ map { decode('yaml', "---\nt: $_\n")->{t} } "caf\xc3\xa9", "\x{263a}" ], [ "caf\x{e9}", "\x{263a}" ], '  ...and takes it, or text');
{
	unicode_mode(1);
	is_deeply([ map { decode('yaml', "---\nt: $_\n")->{t} } "caf\xc3\xa9", "caf\x{e9}", decode('utf8', "caf\xc3\xa9") ], [ ("caf\x{e9}") x 3 ], '  ...bytes or text in character mode');
	my $text = join '|', map { encode('yaml', { t => $_ }) } "caf\x{e9}", "caf\x{263a}";
	ok($text =~ /caf\x{e9}\W.*caf\x{263a}/s && encode('http', encode('yaml', "\x{e9}")) =~ /%C3%A9/, '  ...and it gives text there, that other schemes take as UTF-8') or diag($text);
	unicode_mode(0);
}
my $two = "---\na: 1\n---\nb: 2\n";
is_deeply([ scalar(decode('yaml', $two)), decode('yaml', $two) ], [ { a => 1 }, { a => 1 }, { b => 2 } ], 'the first document in scalar context, and all in list');
is_deeply([ decode('yaml', encode('yaml', [1], { b => 2 })) ], [ [1], { b => 2 } ], '  ...and several arguments give several');
is_deeply([ @got, @perl ], [], 'nothing was reported');

# Input from outside
{
	package Evil;
	our $ran = 0;
	sub new { return bless {}, shift }
	sub DESTROY { $ran++ }
}
{
	no warnings 'once';
	local ($YAML::XS::LoadBlessed, $YAML::XS::LoadCode) = (1, 1);    # as a program may have set them
	is_deeply([ grep { ref(decode('yaml', $_, { error => \my $why }) // '') eq 'Evil' } "--- !!perl/hash:Evil\na: 1\n", "--- !!perl/array:Evil\n- 1\n" ], [], 'yaml makes no objects');
	is($Evil::ran, 0, '  ...so nothing of its class runs');
	my $r = decode('yaml', qq{--- !!perl/code "{ \$Evil::ran++ }"\n}, { error => \my $why });
	$r->() if (ref $r eq 'CODE');
	is($Evil::ran, 0, '  ...nor any code');
}
my @self = ("---\na: &x\n  - 1\n  - *x\n", "---\na: &x\n  b: *x\n", "---\na: &x\n  - &y\n    - *x\n    - *y\n");
is(scalar(grep { my @r = decode('yaml', $_, { error => \my $why }); !@r && defined $why } @self), 3, 'yaml that refers to itself is refused');
# The core module takes no aliases at all, so this is only for the others
my $shared = decode('yaml', "---\na: &x\n  - 1\nb: *x\nc: *x\n", { error => \my $none });
is_deeply($none // $shared, $none // { a => [1], b => [1], c => [1] }, '  ...but one alias used twice is not');

my %leak = (json => '{"pw":"hunter2" oops}', yaml => "---\npw: hunter2\n\tx: \"hunter2\n");
for my $scheme (sort keys %leak) {
	@got = ();
	my @r = decode($scheme, $leak{$scheme});
	is(scalar(@got) . @r, '10', "malformed $scheme: one report, an empty list");
	my $reason = $scheme eq 'yaml' ? qr/(?:error at line \d+|syntax error)/ : qr/\D+, at character offset \d+/;
	like($got[0], qr/^error: decode: cannot parse $scheme input: $reason$/, '  ...with a reason, that never holds the input');
}
decode('yaml', "%pw: hunter2\n---\n- 1\n", { error => \my $why });
is_deeply(\@perl, [], 'Perl gave no warnings');
done_testing;
