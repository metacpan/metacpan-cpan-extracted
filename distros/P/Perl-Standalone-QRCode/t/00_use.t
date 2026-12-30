use v5.24;
use warnings;
use Test::More;
use Perl::Standalone::QRCode;

ok !grep(m{^Perl/Standalone/QRCode/(?:Encoder|Decoder)/}, keys %INC),
    'loading the Perl module loads neither native image';

done_testing;
