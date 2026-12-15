# -*- perl -*-
BEGIN
{
    use strict;
    use warnings;
    use Test::More qw( no_plan );
};

use strict;
use warnings;

BEGIN
{
    use strict;
    use warnings;
    use_ok( 'Cookie' );
    use_ok( 'Cookie::Crypto' );
    use_ok( 'Cookie::Domain' );
    use_ok( 'Cookie::Jar' );
};

__END__


