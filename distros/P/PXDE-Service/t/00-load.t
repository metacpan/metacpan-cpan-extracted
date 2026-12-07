use v5.36;
use Test::More;
use_ok($_) for qw(PXDE::Service PXDE::Service::Protocol PXDE::Service::IPC
    PXDE::Service::Endpoint PXDE::Service::Server PXDE::Service::Client PXDE::Service::Catalog PXDE::Service::Icons PXDE::Service::Launcher PXDE::Service::Desktop);
is $PXDE::Service::VERSION, '0.001', 'version';
done_testing;
