#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Crypt::Symmetric::Primitives ();

# What a program may import, and what it may not.

my @functions = qw(blake2b argon2id seal open_sealed random_bytes equal);

{
    no warnings 'once';
    is_deeply([ sort @Crypt::Symmetric::Primitives::EXPORT_OK ], [ sort @functions ], 'the six functions can be imported, and nothing else');
    is_deeply(\@Crypt::Symmetric::Primitives::EXPORT, [], 'nothing is imported unless it is asked for');
    is_deeply($Crypt::Symmetric::Primitives::EXPORT_TAGS{all}, \@functions, ':all is the six');
    is(join(' ', sort keys %Crypt::Symmetric::Primitives::EXPORT_TAGS), 'all', 'and that is the one tag there is');
}
is_deeply([ grep { !defined &{"Crypt::Symmetric::Primitives::$_"} } @functions ], [], 'every name that can be imported is a function that is there');

sub has { my ($package) = @_; return join ' ', grep { $package->can($_) } @functions }

{ package Asked::Nothing; use Crypt::Symmetric::Primitives; }
{ package Asked::Two; use Crypt::Symmetric::Primitives qw(seal open_sealed); }
{ package Asked::All; use Crypt::Symmetric::Primitives qw(:all); }
{ package Asked::Less; use Crypt::Symmetric::Primitives qw(:all !argon2id); }

is(has('Asked::Nothing'), '', 'a bare use imports nothing');
is(has('Asked::Two'), 'seal open_sealed', 'two names asked for are the two imported');
is(has('Asked::All'), "@functions", ':all imports the six');
is(has('Asked::Less'), 'blake2b seal open_sealed random_bytes equal', 'a name can be left out of a tag');
is_deeply([ grep { \&{"Asked::All::$_"} != \&{"Crypt::Symmetric::Primitives::$_"} } @functions ], [], 'what is imported is the function itself');

for my $name (@functions) {
    my $fine = eval "package Asked::Only::$name; use Crypt::Symmetric::Primitives qw($name); 1";
    ok($fine, "$name can be asked for alone") or diag $@;
    is(has("Asked::Only::$name"), $name, "and is then the one name imported");
}

{
    package Asked::Calls;
    use Crypt::Symmetric::Primitives qw(:all);
    ::is(unpack('H*', blake2b('abc', 32)), unpack('H*', Crypt::Symmetric::Primitives::blake2b('abc', 32)), 'an imported function answers as it does by its full name');
    my ($key, $nonce) = (random_bytes(32), random_bytes(24));
    ::is(open_sealed($key, $nonce, seal($key, $nonce, 'a message')), 'a message', 'and three of them together');
    my %cost = (password => 'p', salt => 'saltsalt', memory => 8, passes => 1);
    ::ok(equal(argon2id(%cost), Crypt::Symmetric::Primitives::argon2id(%cost)), 'and the other two');
}

for my $name ('_wipe', '_random_fails', 'nope') {
    my $fine = eval "package Asked::Refused; use Crypt::Symmetric::Primitives qw($name); 1";
    ok(!$fine && $@ =~ /"\Q$name\E" is not exported by the Crypt::Symmetric::Primitives module/, "$name is not exported, and asking for it says so");
}
is(has('Asked::Refused'), '', 'and nothing was imported by any of those');

done_testing;
