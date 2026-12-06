package FNATest;
use strict;
use warnings;
use Test::More;
use IPC::Cmd qw(can_run);
use base 'Exporter';
our @EXPORT_OK = qw(require_backend make_identities);

sub openssl_listing {
    open my $pipe, '-|', 'openssl', @_ or die "Cannot run openssl: $!";
    local $/;
    my $listing = <$pipe>;
    close $pipe or die "openssl @_ failed";
    return defined($listing) ? $listing : '';
}

sub require_backend {
    # The standalone FNA API can be installed without the external PQ backend.
    plan skip_all => 'FNA exchange requires /dev/stdin and /dev/stdout'
        unless -e '/dev/stdin' && -e '/dev/stdout';
    plan skip_all => 'FNA exchange requires the OpenSSL 3.5+ CLI'
        unless can_run('openssl');

    my ($major, $minor) = openssl_listing('version') =~ /^OpenSSL (\d+)\.(\d+)/;
    plan skip_all => 'FNA exchange requires OpenSSL 3.5 or later'
        unless defined($major) && ($major > 3 || ($major == 3 && $minor >= 5));
    for my $feature (['-kem-algorithms', 'ML-KEM-768'],
                     ['-signature-algorithms', 'ML-DSA-65']) {
        my ($option, $name) = @$feature;
        plan skip_all => "OpenSSL provider does not advertise $name"
            unless openssl_listing('list', $option) =~ /\b\Q$name\E\b/i;
    }
}

sub make_identities {
    my ($dir) = @_;
    for my $who (qw(alice bob other)) {
        my @protect = $who eq 'alice' ? ('-aes-256-cbc','-pass','stdin') : ();
        if (@protect) {
            open my $cmd,'|-','openssl','genpkey','-algorithm','ML-DSA-65',@protect,'-out',"$dir/$who.pem" or die $!;
            print {$cmd} "test only passphrase\n"; close $cmd or die 'genpkey';
            open my $pub,'|-','openssl','pkey','-in',"$dir/$who.pem",'-passin','stdin','-pubout','-out',"$dir/$who.pub" or die $!;
            print {$pub} "test only passphrase\n"; close $pub or die 'pkey';
        } else {
            system('openssl','genpkey','-algorithm','ML-DSA-65','-out',"$dir/$who.pem")==0 or die 'genpkey';
            system('openssl','pkey','-in',"$dir/$who.pem",'-pubout','-out',"$dir/$who.pub")==0 or die 'pkey';
        }
    }
}

1;
