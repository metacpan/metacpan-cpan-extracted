package App::perlc::Plugin::EnvOverrideJson;

use strict;
use warnings;

use App::perlc::Util qw(
    lazy_decode_json
);

use parent 'App::perlc::Plugin';

# Store each json hash decoded, validated as added, so a bad option fails
# before generated script built, and the checked process needs no JSON::PP.
# Each: hash of key to string, number or undef.
sub build_add_config {
    my ( $self, $json ) = @_;

    my $overrides = eval { lazy_decode_json($json) };

    if ( ref $overrides ne 'HASH' ) {
        $self->throw_usage_error("--env-override-json $json must be a json hash");
    }

    for my $key ( sort keys %$overrides ) {
        if ( ref $overrides->{$key} ) {
            $self->throw_usage_error("--env-override-json $key must be a string, number, or null");
        }
    }

    return $self->SUPER::build_add_config($overrides);
}

# Set %ENV before any package used
sub on_runtime_setup {
    my $self = shift;

    for my $overrides ( @{ $self->config } ) {
        for my $key ( sort keys %$overrides ) {
            if ( defined $overrides->{$key} ) {
                $ENV{$key} = $overrides->{$key};    ## no critic (RequireLocalizedPunctuationVars) the overrides are meant to last
            } else {
                delete $ENV{$key};
            }
        }
    }

    return;
}

1;

__END__
