use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK 0.002 {
    field $name    :param :reader = 'Azure::SDK';
    field $version :param :reader = $Azure::SDK::VERSION;
}

1;

# Documentation lives in Azure/SDK.pod, which MetaCPAN and perldoc render as
# the distribution landing page.