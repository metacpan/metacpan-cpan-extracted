package QRCodeTest;
use v5.24;
use warnings;

use Perl::Standalone::Native ();
use Test::More ();

sub require_target {
    my $target = eval { Perl::Standalone::Native::target() };
    if ($@) {
        die $@ unless $@ =~ /\AUnsupported native /;
        Test::More::plan(skip_all => $@);
    }

    # Native supports more targets than the bundled QR images.
    Test::More::plan(skip_all => "No QR code images for $target")
        unless $target =~ /\A(?:linux_amd64|linux_arm64|darwin_arm64)\z/;
    return $target;
}

1;
