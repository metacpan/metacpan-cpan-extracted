use strict;
use warnings;

use Test2::V0;
use Test::Pod::Coverage 1.08;

all_pod_coverage_ok( { also_private => [ qr/\A(?:BUILD|BUILDARGS|DEMOLISH)\z/, qr/\A(?:is|assert|to)_/ ] } );
