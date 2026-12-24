package main;

use strict;
use warnings;

use Astro::App::Satpass2;
use Test::More 0.88;

note 'Things needed for authortest';

require_ok 'Astro::SIMBAD::Client';
require_ok 'Astro::SpaceTrack';
cmp_ok( Astro::SpaceTrack->VERSION(), '>=',
    Astro::App::Satpass2->ASTRO_SPACETRACK_VERSION(),
    'Have required version of Astro::SpaceTrack' );
require_ok 'Date::Manip';
ok eval {
    Date::Manip->VERSION( 6 );
    1;
}, 'Installed Date::Manip is v6 or above';
require_ok 'DateTime';
require_ok 'DateTime::TimeZone';
require_ok 'Geo::WebService::Elevation::USGS';
require_ok 'Perl::MinimumVersion';
require_ok 'Test::CPAN::Changes';
require_ok 'Test::Kwalitee';
require_ok 'Test::MockTime';
require_ok 'Test::Perl::Critic';
require_ok 'Test::Without::Module';
require_ok 'Time::HiRes';

ok -f 'date_manip_v5/Date/Manip.pm',
    'Have Date::Manip v5 for regression testing';

note 'Other author requirements';

require_ok 'CPAN::Meta';
require_ok 'Module::Metadata';

done_testing;

1;

# ex: set textwidth=72 :
