use strict;
use warnings;

use Test::More;

use_ok 'SQL::Abstract::XS';
ok $SQL::Abstract::XS::VERSION, 'has a version';
can_ok 'SQL::Abstract::XS', qw(new select insert update delete where values);

my $sql = SQL::Abstract::XS->new;
isa_ok $sql, 'SQL::Abstract::XS';
is_deeply [$sql->select('users', '*', {id => 23})], ['SELECT * FROM users WHERE id = ?', 23], 'right statement';

done_testing;
