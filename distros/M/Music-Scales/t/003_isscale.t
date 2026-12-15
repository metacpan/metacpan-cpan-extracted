# -*- perl -*-

# t/003_isscale.t - check mode names are ok

use Test::Simple tests => 12;
use Music::Scales qw(is_scale);

ok(!is_scale('x'), 'x');
ok(is_scale('major'), 'major');
ok(is_scale('maj'), 'maj');
ok(is_scale('minor'), 'minor');
ok(is_scale('min'), 'min');
ok(is_scale('m'), 'm');
ok(is_scale('pentatonicmajor'), 'pentatonicmajor');
ok(is_scale('pmajor'), 'pmajor');
ok(is_scale('pmaj'), 'pmaj');
ok(is_scale('pentatonicminor'), 'pentatonicminor');
ok(is_scale('pmin'), 'pmin');
ok(is_scale('pminor'), 'pminor');