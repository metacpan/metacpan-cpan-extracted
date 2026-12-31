BEGIN { %ENV = () }

use strict;
use Test::More tests => 6;
use re::engine::PCRE2;

# implemented in perl5 since 5.29.9 [perl #132367]
# before pcre extension only: perl: Variable length lookbehind not implemented
ok("Hello, world" !~ /(?<=Moose|Mo), (world)/);
ok(!$1); # v5.29.9 returns '', before undef

ok("Hello, world" =~ /(?<=Hello|Hi), (world)/);
is($1, 'world');

no re::engine::PCRE2;
# core: an error before 5.30, experimental with a default warning before 5.36
ok(!eval 'no warnings; "Hello, world" =~ /(?<=Moose|Mo), (world)/'); # undef or ''

if (fork) {
    ok(1);
}

