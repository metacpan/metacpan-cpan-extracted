use strict;
use warnings;
use PETSGI;
use PETSGI::App::X16Catalog ();

PETSGI->run_x16_pages(PETSGI::App::X16Catalog::pages(
    root => $ENV{PETSGI_X16FILES_ROOT},
    template => $ENV{PETSGI_X16FILES_TT} ?
        "$ENV{PETSGI_X16FILES_APP}/x16files-details.tt" : undef,
));
1;
