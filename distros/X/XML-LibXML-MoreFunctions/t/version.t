use strict;
use warnings;

use Test::More;
use XML::LibXML;
use XML::LibXML::MoreFunctions;

like (&XML::LibXML::MoreFunctions::_libxml2Version (), qr/^\d+/, 'version of libxml2');

eval { &XML::LibXML::MoreFunctions::_checkVersion ('20914', '20914-GITv2.9.14') };
is ($@, '', 'same version');

eval { &XML::LibXML::MoreFunctions::_checkVersion ('21504', '20914') };
like ($@, qr/uses libxml2 21504, but XML::LibXML uses libxml2 20914/, 'two versions');

&done_testing ();
