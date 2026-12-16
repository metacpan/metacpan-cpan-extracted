use strict;
use warnings;
use Test::More tests => 8;

use_ok('Music::Scales');

ok(!main->can('get_scale_notes'),   'get_scale_notes not exported by default');
ok(!main->can('get_scale_nums'),    'get_scale_nums not exported by default');
ok(!main->can('get_scale_offsets'), 'get_scale_offsets not exported by default');
ok(!main->can('get_scale_MIDI'),    'get_scale_MIDI not exported by default');
ok(!main->can('get_scale_PDL'),     'get_scale_PDL not exported by default');
ok(!main->can('is_scale'),          'is_scale not exported by default');
ok(Music::Scales->VERSION,          'module has a version');