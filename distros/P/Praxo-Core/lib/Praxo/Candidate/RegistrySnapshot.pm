package Praxo::Candidate::RegistrySnapshot;

use strict;
use warnings;
use Praxo::Errors ();

sub new {
    my ($class, $tools, $specs) = @_;
    my @sorted = sort { $a->{name} cmp $b->{name} } @$specs;
    return bless { tools => $tools, specs => \@sorted }, $class;
}

sub get {
    my ($self, $name) = @_;
    Praxo::Errors::praxo_error('TOOL_NOT_FOUND', 'tool is not registered')
        unless exists $self->{tools}{$name};
    return $self->{tools}{$name};
}

sub specs { $_[0]->{specs} }

1;
