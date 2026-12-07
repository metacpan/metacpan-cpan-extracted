package Unblock::HTTP::_EngineFactory;

use strict;
use warnings;
use Carp qw(croak);

my %ENGINE = (
    'http/1.1' => ['Unblock::HTTP1', '0.13'],
    h2 => ['Unblock::HTTP2', '0.13'],
    h3 => ['Unblock::HTTP3', '0.14'],
);

# Loading and construction are separate so tests can check the same
# compatibility contract without constructing an engine.
sub load_engine {
    my ($class, $role, $protocol) = @_;
    croak 'engine role must be Client or Server'
        unless defined($role) && ($role eq 'Client' || $role eq 'Server');
    croak 'protocol must be a scalar' unless defined($protocol) && !ref($protocol);
    croak "unsupported HTTP protocol '$protocol'" unless exists $ENGINE{$protocol};
    my ($base, $minimum) = @{ $ENGINE{$protocol} };
    my $module = $base . '::' . $role;
    (my $file = $module) =~ s{::}{/}g;
    my $loaded = eval { require "$file.pm"; $module->VERSION($minimum); 1 };
    croak "enabled HTTP protocol '$protocol' requires $module ($base $minimum or newer): $@"
        unless $loaded;
    if ($role eq 'Server') {
        my $transaction = $base . '::Transaction';
        croak "$module requires $base $minimum or newer with transaction on_data and on_finish; upgrade or reinstall $base"
            unless $transaction->can('on_data') && $transaction->can('on_finish');
    }
    return $module;
}

sub create {
    my ($class, $role, $protocol, %options) = @_;
    my $module = $class->load_engine($role, $protocol);
    return $module->new(%options);
}

1;
