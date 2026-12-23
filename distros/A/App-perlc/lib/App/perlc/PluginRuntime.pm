package App::perlc::PluginRuntime;

use strict;
use warnings;

use App::perlc::LibPath;
use App::perlc::Util qw(lazy_confess);

# What runtime plugins see of the generated script's run, as $self->runtime:
# only what App::perlc::Plugin documents, not App::perlc::Runtime itself

sub new {
    my ( $class, %args ) = @_;

    # Can be 0
    my $package_count = delete $args{package_count};
    lazy_confess('package_count is required') if !defined $package_count;

    lazy_confess("Unrecognized parameters: @{[ keys %args ]}") if keys %args;

    my $plugin_runtime = bless { package_count => $package_count }, $class;

    return $plugin_runtime;
}

sub lib_path {
    return App::perlc::LibPath::lib_path();
}

sub package_count {
    my $self = shift;

    return $self->{package_count};
}

1;
