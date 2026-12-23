package App::perlc::PluginBuild;

use strict;
use warnings;

use Carp qw(confess);

use App::perlc::LibPath;

# What build plugins see of the build, as $self->build: only what
# App::perlc::Plugin documents, not App::perlc itself

# relative_files: the packages as they stand at the build step
sub new {
    my ( $class, %args ) = @_;

    my $relative_files = delete $args{relative_files} or confess 'relative_files is required';

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my $plugin_build = bless { relative_files => $relative_files }, $class;

    return $plugin_build;
}

sub lib_path {
    return App::perlc::LibPath::lib_path();
}

sub relative_files {
    my $self = shift;

    return @{ $self->{relative_files} };
}

1;
