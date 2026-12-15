use strict;
use warnings;

use Test::More;

my $class = 'Text::MultiMarkdown7::XS';

use_ok( $class ) or BAIL_OUT( "$class did not compile" );

my $version = $class->mmd_version;
like( $version, qr/\A7\./, 'the bundled library is MultiMarkdown 7' );
diag( "MultiMarkdown $version" );

done_testing();
