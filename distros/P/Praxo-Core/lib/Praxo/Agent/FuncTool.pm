package Praxo::Agent::FuncTool;

use strict;
use warnings;
use Praxo::Models ();

sub new {
    my ($class, $name, $description, $function, $parameters, $risk) = @_;
    return bless {
        name => $name // '',
        description => $description // '',
        function => $function,
        parameters => $parameters,
        risk => $risk,
    }, $class;
}

sub name { $_[0]->{name} }
sub description { $_[0]->{description} }
sub invoke { $_[0]->{function}->($_[1]) }

sub spec {
    my ($self) = @_;
    return Praxo::Models::tool_spec(
        name => $self->{name},
        description => $self->{description},
        parameters => $self->{parameters},
        risk => $self->{risk},
    );
}

1;
