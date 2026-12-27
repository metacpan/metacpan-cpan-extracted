package Spec04Support;

use strict;
use warnings;
use Exporter 'import';
use FindBin;
use File::Spec ();
use Praxo::Json ();
use Praxo::Models ();
use Praxo::Agent ();
use Praxo::Candidate::Options ();

our @EXPORT = qw(read_bytes fixture clone options session);

sub read_bytes {
    open my $fh, '<:raw', $_[0] or die "read $_[0]: $!";
    local $/;
    return <$fh>;
}

sub fixture {
    my ($file) = @_;
    my $root = $ENV{PRAXO_SPEC_ROOT}
        // File::Spec->catdir($FindBin::Bin, '..', '..', '..', 'spec');
    return Praxo::Json::parse(read_bytes(File::Spec->catfile($root, $file)));
}

sub clone { Praxo::Json::parse(Praxo::Json::stringify($_[0])) }
sub session { Praxo::Models::session(id => 'spec04') }

sub options {
    my ($steps, $effects) = @_;
    my $model = Spec04Support::Model->new($steps);
    my $options = Praxo::Candidate::Options->new($model);
    $options->{policy} = sub { Praxo::Models::decision(allowed => 1) };
    $options->{allowed_tools} = ['read', 'write'];
    $options->{tools} = Praxo::Agent::ToolRegistry->new;
    for my $name (qw(read write)) {
        $options->{tools}->register(Praxo::Agent::FuncTool->new($name, $name, sub {
            push @$effects, [$name, clone($_[0])] if $effects;
            return $_[0];
        }));
    }
    return $options;
}

package Spec04Support::Model;

sub new { bless { steps => Spec04Support::clone($_[1]), calls => 0, requests => [] }, $_[0] }
sub generate {
    my ($self, $request) = @_;
    push @{ $self->{requests} }, Spec04Support::clone($request);
    $self->{calls}++;
    my $step = shift @{ $self->{steps} };
    die 'script exhausted' unless $step;
    die 'model failure' if $step->{fail};
    return Praxo::Models::response(message => Praxo::Models::message_assistant(
        $step->{content} // '', $step->{toolCalls} // []));
}

package Spec04Support::Sink;

sub new { bless { types => [] }, $_[0] }
sub emit { push @{ $_[0]->{types} }, $_[1]{type} }

1;
