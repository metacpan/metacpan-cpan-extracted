package App::perlc::Plugin::Ignore;

use strict;
use warnings;

use App::perlc::RelativeFile;
use App::perlc::Util qw(any);

use parent 'App::perlc::Plugin';

# Each config a file, dir, package or namespace in lib dir to leave out of test
# script.  Ignoring a dir or namespace ignores everything beneath it.

# App::perlc::RelativeFile of each config
sub ignored {
    my $self = shift;

    return $self->{ignored} ||= [];
}

# Validated as each added (a RelativeFile must exist), so a bad option fails
# before generated script built
sub build_add_config {
    my ( $self, $ignore ) = @_;

    my $relative_file = App::perlc::RelativeFile->new(
        option => '--ignore',
        value  => $ignore,
    );

    push @{ $self->ignored }, $relative_file;

    return $self->SUPER::build_add_config($ignore);
}

sub on_build_filter {
    my ( $self, $relative_file ) = @_;

    my $is_ignored = any { $_->subsumes($relative_file) } @{ $self->ignored };

    return !$is_ignored;
}

1;

__END__
