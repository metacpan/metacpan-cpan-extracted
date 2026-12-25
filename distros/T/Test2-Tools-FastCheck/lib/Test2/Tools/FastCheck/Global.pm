package Test2::Tools::FastCheck::Global;

use v5.36;

# Ported from src/check/runner/configuration/GlobalParameters.ts and
# src/check/runner/configuration/GlobalPlugins.ts

use Exporter 'import';

our @EXPORT_OK = qw(
    configure_global read_configure_global reset_configure_global
    install_global_plugin read_installed_global_plugins reset_global_plugins
);

my $global_parameters = {};
my %global_plugins    = (pre => [], post => []);

sub configure_global ($parameters) {
    $global_parameters = $parameters;
    return;
}

sub read_configure_global () { $global_parameters }

sub reset_configure_global () {
    $global_parameters = {};
    return;
}

sub install_global_plugin ($plugin, $position = 'pre') {
    die "Unknown position '$position', expected 'pre' or 'post'\n"
        unless $global_plugins{$position};
    push @{ $global_plugins{$position} }, $plugin;
    return;
}

sub read_installed_global_plugins ($position) { @{ $global_plugins{$position} } }

sub reset_global_plugins () {
    %global_plugins = (pre => [], post => []);
    return;
}

1;
