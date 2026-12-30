#!/usr/bin/env perl
# structure() / st(): the shape of a data structure, as text.
#
# The expected text of the cases after "merging" below is what 0.024's
# structure() printed for them, before 0.0241 stopped copying the values it
# merges; that rewrite was to change no output.
require 5.010001;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Capture::Tiny 'capture';
use Cn::Util ':all';

sub shape { structure($_[0], output => 'string', color => 0) }

is( shape({ a => 1, b => 'x' }), <<'END', 'a flat hash' );
HASH{2}
    a: number
    b: string
END

# --- A scalar ref keeps the depth it was found at. ---
# --- Its referent's children used to drop back to depth 1. ---
is( shape({ a => { ptr => \{ x => 1, y => 2 } } }), <<'END', 'hash under a scalar ref, nested in hashes' );
HASH{1}
    a: HASH{1}
        ptr: \ HASH{2}
            x: number
            y: number
END
is( shape([ \[1, 2] ]), <<'END', 'array under a scalar ref, inside an array' );
ARRAY[1]
    [*]: \ ARRAY[2]
        [*]: number
END
is( shape(\{ a => 1 }), <<'END', 'scalar ref at the top level' );
\ HASH{1}
    a: number
END
is( shape({ r => \\'s' }), <<'END', 'ref to a ref' );
HASH{1}
    r: \ \ string
END

my %h = (k => [1, 2]);
is( st(%h, output => 'string', color => 0), <<'END', 'st takes the variable itself' );
HASH{1}
    k: ARRAY[2]
        [*]: number
END

# --- merging, as 0.024 printed it ---
is( shape([ { a => 1 }, 'q', undef, [ 2 ] ]), <<'END', 'values of different kinds become a union' );
ARRAY[4]
    [*]: UNION
        <ARRAY> ARRAY[1]
            [*]: number
        <HASH> HASH{1}
            a: number
        <null> null
        <string> string
END
is( shape([ { a => 1, b => 'x' }, { a => 2 } ]), <<'END', 'a key missing from some records is optional' );
ARRAY[2]
    [*]: HASH{2} (from 2 instances)
        a: number
        b?: string
END
my $cyc = { name => 'root' };
$cyc->{self} = $cyc;
is( shape($cyc), <<'END', 'a hash that contains itself' );
HASH{2}
    name: string
    self: (cycle)
END
# A reference to something already being described further out is not
# followed again.  Up to 0.0242 it was always called a cycle; it is one only
# when it leads back to the container that holds it.
{
	my $shared = { x => 1 };
	my $holder = { child => $shared };
	is( shape([ $holder, $shared ]), <<'END', 'a hash shared by two places is shown above, not a cycle' );
ARRAY[2]
    [*]: HASH{2} (from 2 instances)
        child?: (shown above)
        x?: number
END
	$shared->{back} = $holder;
	is( shape([ $holder, $shared ]), <<'END', 'two hashes that refer to each other are a cycle both ways' );
ARRAY[2]
    [*]: HASH{3} (from 2 instances)
        back?: (cycle)
        child?: (cycle)
        x?: number
END
	delete $shared->{back};
	# $shared's loop through its own "me" must not make $holder's "child" a cycle.
	$shared->{me} = $shared;
	is( shape([ $holder, $shared ]), <<'END', 'a loop under another key does not make a shared hash a cycle' );
ARRAY[2]
    [*]: HASH{3} (from 2 instances)
        child?: (shown above)
        me?: (cycle)
        x?: number
END
	my ($p, $q, $r) = ({}, {}, { n => 1 });
	$p->{c} = $r;
	$q->{c} = $q;
	is( shape([ $p, $q, $r ]), <<'END', 'a place holding both kinds shows both' );
ARRAY[3]
    [*]: HASH{2} (from 3 instances)
        c?: (cycle)|(shown above)
        n?: number
END
	my $x = [];
	push @$x, $x;
	is( shape($x), "ARRAY[1]\n    [*]: (cycle)\n", 'an array that contains itself' );
	my $s;
	$s = \$s;
	is( shape(\$s), "\\ (cycle)\n", 'a scalar reference to itself' );
	# 5,000 nodes, past the 100 levels at which a recursive search would warn
	# "Deep recursion" and so die under FATAL warnings.
	my $head = { n => 0 };
	my $node = $head;
	for my $i (1 .. 5000) {
		$node->{next} = { n => $i, prev => $node };
		$node = $node->{next};
	}
	my $deep = $head;
	$deep = $deep->{next} for 1 .. 4998;
	$deep->{back_to_head} = $head;
	like( structure($head, output => 'string', color => 0, max_depth => 3), qr/prev: \(cycle\)/,
		'a 5,000-node linked list is searched for loops without recursion' );
}
is( shape([ [], [ 1, 'x' ], [ 3 ] ]), <<'END', 'arrays of different lengths merge their elements' );
ARRAY[3]
    [*]: ARRAY[0-2] (from 3 instances)
        [*]: UNION
            <number> number
            <string> string
END
is( shape([ bless({ a => 1 }, 'Foo'), { a => 2 } ]), <<'END', 'a blessed hash is not merged with a plain one' );
ARRAY[2]
    [*]: UNION
        <Foo=HASH> Foo=HASH{1}
            a: number
        <HASH> HASH{1}
            a: number
END
is( structure({ map { ("k$_" => { v => $_ }) } 1 .. 5 }, output => 'string', color => 0, hash_max => 4), <<'END', 'a hash wider than hash_max merges its values' );
HASH{5} (keys merged)
    <*>: HASH{1} (from 5 instances)
        v: number
END
is( structure({ a => { b => { c => 1 } } }, output => 'string', color => 0, max_depth => 2), <<'END', 'max_depth stops the descent' );
HASH{1}
    a: HASH{1}
        b: (...)
END

# 0.023 died with "Use of uninitialized value" from the line that read it.
ok( !eval { structure({}, output => 'string', color => undef); 1 }, 'color => undef dies' );
like( $@, qr/color must be defined/, '...with its own message' );

# --- 0.0244 ---
# Data 100 levels deep died of "Deep recursion".
{
	my $deep = 1;
	$deep = [$deep] for 1 .. 300;
	my $out = eval { shape($deep) };
	is( $@, '', 'data 300 levels deep is described' );
	is( ($out // '') =~ tr/\n//, 301, '...to the bottom' );
	my $list = { n => 0 };
	$list = { n => $_, next => $list } for 1 .. 300;
	my $nodes = () = (eval { shape($list) } // '') =~ /next: HASH/g;
	is( $nodes, 300, 'and so is a linked list of 300 nodes' );
}

# A key that is not Latin-1 died of "Wide character" when printed.
for my $output ('stdout', 'stderr') {
	my @got = capture { eval { structure({ "\x{3b1}" => 1 }, output => $output, color => 0) } };
	is( $got[$output eq 'stdout' ? 0 : 1], "HASH{1}\n    \xce\xb1: number\n", "a Greek key is printed as UTF-8 to $output" );
	is( $got[$output eq 'stdout' ? 1 : 0], '', '...and nothing to the other' );
}

# What is cut off is shown beside whatever else is at its place.  Up to 0.0243
# the label was lost unless every value there was cut off.
{
	my $self = [];
	push @$self, $self, [];
	is( shape($self), <<'END', 'a cycle beside an empty array' );
ARRAY[2]
    [*]: (cycle)|ARRAY[0]
        (empty)
END
	my $node = { n => 1 };
	$node->{kids} = [ $node, { n => 2 } ];
	is( shape($node), <<'END', 'a cycle beside a hash' );
HASH{2}
    kids: ARRAY[2]
        [*]: (cycle)|HASH{1}
            n: number
    n: number
END
	is( structure($node, output => 'string', color => 0, max_depth => 2), <<'END', 'a cycle at max_depth' );
HASH{2}
    kids: ARRAY[2]
        [*]: (...)|(cycle)
    n: number
END
	my $ref;
	$ref = [ \$ref, \1 ];
	is( shape($ref), <<'END', 'a scalar reference that leads back, beside one that does not' );
ARRAY[2]
    [*]: UNION
        <REF> \ (cycle)
        <SCALAR> \ number
END
}

# NO_COLOR counts unless it is empty, and "0" is not empty.  Term::ANSIColor
# looks at it too from version 5, so colored() is replaced here.
{
	require Term::ANSIColor;
	no warnings 'redefine';
	local *Term::ANSIColor::colored = sub { "<$_[1]>" };
	local $ENV{CLICOLOR_FORCE} = 1;
	for my $case ([ undef, "<HASH{0}>\n" ], [ '', "<HASH{0}>\n" ], [ 0, "HASH{0}\n" ], [ 1, "HASH{0}\n" ]) {
		my ($value, $want) = @$case;
		local $ENV{NO_COLOR} = $value;
		delete $ENV{NO_COLOR} unless defined $value;
		is( structure({}, output => 'string'), $want, 'color => auto with NO_COLOR ' . (defined $value ? "'$value'" : 'unset') );
	}
	delete $ENV{CLICOLOR_FORCE};
	is( structure({}, output => 'string'), "HASH{0}\n", 'a returned string is not colored by default' );
}

{
	eval { die "the caller's\n" };
	shape({ a => [1] });
	like( $@, qr/\Athe caller's/, 'structure leaves $@ alone' );
}

# --- faults that Kimi K3.1 Pro proposed and the suite of 0.0243 did not
# --- notice (cnutil.kimi3.1pro.check.py mutants, 2026-12-29) ---
{
	local $ENV{NO_COLOR};
	delete $ENV{NO_COLOR};
	is( structure(qr/x/, output => 'string', color => 1), Term::ANSIColor::colored(['red'], 'Regexp') . "\n",
		'a kind with no color of its own gets that of "other"' );
}
is( shape(bless {}, 'My::Boolean'), "My::Boolean=HASH{0}\n", 'a class that only sounds like a boolean is shown' );
is( shape(bless [], 'Foo'), "Foo=ARRAY[0]\n    (empty)\n", 'an empty blessed array shows its class' );
is( shape({ r => bless \(my $one = 1), 'Foo' }), "HASH{1}\n    r: Foo=\\ number\n", 'a blessed scalar reference shows its class' );
is( structure([ { a => { b => 1 } }, { a => { b => 2 } } ], output => 'string', color => 0, max_depth => 3), <<'END', 'max_depth counts levels, not containers' );
ARRAY[2]
    [*]: HASH{1} (from 2 instances)
        a: HASH{1} (from 2 instances)
            b: number
END
{
	my $root = { a => 1 };
	$root->{self} = $root;
	is( structure($root, output => 'string', color => 0, hash_max => 1), <<'END', 'a cycle among the merged values of a wide hash' );
HASH{2} (keys merged)
    <*>: UNION
        <HASH> (cycle)
        <number> number
END
	my $obj = bless {}, 'Foo';
	$obj->{self} = $obj;
	is( shape($obj), "Foo=HASH{1}\n    self: (cycle)\n", 'an object that holds itself' );
}
{
	# Three containers in a ring: the loop has to be carried back through the
	# middle one.
	my $ring = {};
	$ring->{b}{c}{a} = $ring;
	is( shape($ring), <<'END', 'a cycle through three hashes' );
HASH{1}
    b: HASH{1}
        c: HASH{1}
            a: (cycle)
END
}
is( shape([ bless(\(my $true = 1), 'JSON::PP::Boolean'), bless(\(my $false = 0), 'Types::Serialiser::Boolean') ]),
	"ARRAY[2]\n    [*]: bool\n", 'the booleans of the JSON modules are bool' );
{
	my %four = map { $_ => 1 } 1 .. 4;
	like( structure(\%four, output => 'string', color => 0, hash_max => 4), qr/\AHASH\{4\}\n/, 'a hash of just hash_max keys is listed by key' );
	is( structure({ map { $_ => [1] } 1 .. 4 }, output => 'string', color => 0, hash_max => 3, max_depth => 1), <<'END', 'max_depth counts the merged entry of a wide hash' );
HASH{4} (keys merged)
    <*>: (...)
END
	is( structure(\[1], output => 'string', color => 0, max_depth => 1), "\\ (...)\n", 'max_depth counts a scalar reference' );
}
ok( !eval { structure({}, output => 'string', colour => 0); 1 }, 'an unknown option dies' );
like( $@, qr/Unrecognized arguments: colour/, '...naming it' );
ok( !eval { structure({}, output => 'file'); 1 }, 'an unknown output dies' );
like( $@, qr/output must be one of/, '...listing what is accepted' );
is( shape(bless sub { 1 }, 'Foo'), "Foo\n", 'a blessed code reference shows its class' );
is( shape(bless \(my $inner = \1), 'Foo'), "Foo=\\ \\ number\n", 'a blessed reference to a reference shows its class' );
like( structure({ map { $_ => 1 } 1 .. 40 }, output => 'string', color => 0, hash_max => 0), qr/\AHASH\{40\}\n    1: number\n/,
	'hash_max => 0 lists every key of a wide hash' );
is( shape([ [1, 2, 3], [1], [1, 2] ]), <<'END', 'arrays of several lengths, the longest first' );
ARRAY[3]
    [*]: ARRAY[1-3] (from 3 instances)
        [*]: number
END
# A class named "0" is false.  Up to 0.0243 its objects were strings, and a
# string beside one was lost.
is( shape(bless { a => 1 }, '0'), "0=HASH{1}\n    a: number\n", 'an object of a class named "0"' );
is( shape(bless sub { 1 }, '0'), "0\n", '...and one that is code' );
is( shape([ bless({}, '0'), 'text', 1 ]), <<'END', '...beside a string and a number' );
ARRAY[3]
    [*]: UNION
        <0=HASH> 0=HASH{0}
        <number> number
        <string> string
END
is( shape(bless { a => 1 }, "Odd\nClass"), "Odd\nClass=HASH{1}\n    a: number\n", 'an object of a class with a newline in its name' );
{
	my $obj = bless {}, '0';
	$obj->{self} = $obj;
	is( shape($obj), "0=HASH{1}\n    self: (cycle)\n", '...that holds itself' );
}
{
	my $loop = [ [] ];
	push @$loop, $loop;
	is( shape($loop), <<'END', 'a cycle after a value that is not cut off' );
ARRAY[2]
    [*]: (cycle)|ARRAY[0]
        (empty)
END
	my @mixed = ({ k => 1 });
	push @mixed, { k => \@mixed };
	is( shape(\@mixed), <<'END', 'a cycle under a key that holds a number elsewhere' );
ARRAY[2]
    [*]: HASH{1} (from 2 instances)
        k: UNION
            <ARRAY> (cycle)
            <number> number
END
	my $code = { run => sub { 1 } };
	$code->{self} = $code;
	is( shape($code), "HASH{2}\n    run: CODE\n    self: (cycle)\n", 'a cycle beside a code reference' );
}

# A tied container may answer differently each time.  Local::Turns is a hash of
# one key, x, whose fetches return the values it was given, one after another,
# and then the last one for ever.  Local::Drained is an array that has one
# element the first time it is asked, and none from then on.
{
	package Local::Turns;
	sub TIEHASH   { my ($class, @turns) = @_; return bless { turns => \@turns }, $class }
	sub FETCH     { my $t = $_[0]{turns}; return @$t > 1 ? shift @$t : $t->[0] }
	sub FIRSTKEY  { 'x' }
	sub NEXTKEY   { undef }
	sub EXISTS    { 1 }
	sub SCALAR    { 1 }
	package Local::Drained;
	sub TIEARRAY  { my $asked = 0; return bless \$asked, $_[0] }
	sub FETCHSIZE { return ${ $_[0] }++ ? 0 : 1 }
	sub FETCH     { 1 }
}
{
	tie my @queue, 'Local::Drained';
	is( shape(\@queue), "ARRAY[1]\n    [*]: null\n", 'an array that is empty at the second look' );
}
{
	my $root = {};
	tie my %gone, 'Local::Turns', $root, 1;
	$root->{tied} = \%gone;
	is( shape($root), <<'END', 'a value that is cut off and not there at the second look' );
HASH{1}
    tied: HASH{1}
        x: (shown above)
END
	my $loop = {};
	$loop->{up} = $loop;
	tie my %once, 'Local::Turns', $loop, 1;
	is( shape(\%once), <<'END', 'a cycle that is not there at the second look' );
HASH{1}
    x: HASH{1}
        up: (shown above)
END
}

# The default, color => 'auto', colors what goes to a terminal and nothing else.
{
	local $ENV{NO_COLOR};
	local $ENV{CLICOLOR_FORCE};
	delete @ENV{qw(NO_COLOR CLICOLOR_FORCE)};
	my ($out, $err) = capture { structure({}); structure([], output => 'stderr') };
	is( $out, "HASH{0}\n", 'nothing is colored in a pipe' );
	is( $err, "ARRAY[0]\n    (empty)\n", '...on standard error either' );
	SKIP: {
		# An absolute path, against the rule for t/, as /dev/full is in
		# t/json.t: it is the one terminal that can be opened without a module.
		my $tty;
		skip 'no pseudo-terminal can be opened here', 3
			unless $^O eq 'linux' && eval { open $tty, '+<', '/dev/ptmx'; 1 } && -t $tty;
		open my $stdout, '>&', \*STDOUT;
		open STDOUT, '>&', $tty;
		my $shown    = eval { structure({}) };
		my $returned = eval { structure({}, output => 'string') };
		local $ENV{NO_COLOR} = 1;
		my $plain = eval { structure({}) };
		open STDOUT, '>&', $stdout;
		like( $shown, qr/\e\[/, 'what goes to a terminal is colored' );
		is( $returned, "HASH{0}\n", '...what is returned instead is not' );
		is( $plain, "HASH{0}\n", '...and nor is anything with NO_COLOR set' );
	}
}
{
	my $leaf   = {};
	my $holder = { a => $leaf };
	my $root   = [ $leaf, $holder ];
	my $addr   = \&Scalar::Util::refaddr;
	my $comp   = Cn::Util::_structure_scc($root);
	isnt( $comp->{ $addr->($root) }, $comp->{ $addr->($holder) }, 'containers on no loop are components of their own' );
	my $mid = [ {} ];
	$root = [$mid];
	$comp = Cn::Util::_structure_scc($root);
	isnt( $comp->{ $addr->($root) }, $comp->{ $addr->($mid) }, '...in a chain as well' );
}
is( shape([ [1], [2] ]), <<'END', 'arrays of one length are counted' );
ARRAY[2]
    [*]: ARRAY[1] (from 2 instances)
        [*]: number
END
is( shape([ [], [] ]), <<'END', 'empty arrays are counted, and shown as empty' );
ARRAY[2]
    [*]: ARRAY[0] (from 2 instances)
        (empty)
END
is( shape([ map { { "k$_" => 1 } } 1 .. 33 ]), <<'END', 'hashes that are wide only together' );
ARRAY[33]
    [*]: HASH{33} (from 33 instances) (keys merged)
        <*>: number
END
is( shape({ '*' => 1 }), "HASH{1}\n    *: number\n", 'a key that is an asterisk' );
is( shape([ { '*' => 1 }, {} ]), <<'END', 'an optional key that is an asterisk' );
ARRAY[2]
    [*]: HASH{1} (from 2 instances)
        *?: number
END
is( structure(undef, output => 'string', color => 0, as => '0'), "0\nnull\n", 'a header of "0" is printed' );
{
	my $got;
	my ($out) = capture { $got = structure({ a => 1 }, output => 'string', color => 0, as => 'title') };
	is( $out, '', q{output => 'string' prints nothing, header or not} );
	is( $got, "title\nHASH{1}\n    a: number\n", '...and returns both' );
	($out) = capture { $got = structure({ a => 1 }, color => 0) };
	is( $out, "HASH{1}\n    a: number\n", 'the shape goes to STDOUT by default' );
	is( $got, $out, '...and is returned as well' );
}
{
	my @opt = (output => 'string', color => 0);
	my $undef;
	is( st($undef, @opt), "null\n", 'st of a variable that holds undef' );
	my $ref = \42;
	is( st($ref, @opt), "\\ number\n", 'st of a variable that holds a scalar reference' );
	is( st(%h, @opt, as => 'title'), "title\nHASH{1}\n    k: ARRAY[2]\n        [*]: number\n", 'st passes its options on' );
}

done_testing;
