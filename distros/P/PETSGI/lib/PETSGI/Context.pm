package PETSGI::Context;

use strict;
use warnings;

use Util::H2O::More qw(baptise);

sub new {
    my ($class, %args) = @_;
    my %self = (
        request       => $args{request},
        application   => $args{application},
        resource      => $args{resource},
        target        => $args{target},
        session_store => $args{session_store},
        session_token => $args{session_token},
        stash         => $args{stash} || {},
    );
    return baptise \%self, $class,
        qw(request application resource target session_store session_token stash);
}

sub username {
    my ($self) = @_;
    return unless $self->session_store;
    return unless defined $self->session_token && length $self->session_token;
    return $self->session_store->username($self->session_token);
}

sub state {
    my ($self, $name, @set) = @_;
    die "no session store configured\n" unless $self->session_store;
    die "no session token resolved\n"
        unless defined $self->session_token && length $self->session_token;
    return @set
        ? $self->session_store->set($self->session_token, $name, $set[0])
        : $self->session_store->get($self->session_token, $name);
}

sub basic_program {
    my ($self) = @_;
    require PETSGI::BASIC::Program;
    return PETSGI::BASIC::Program->new(start => $self->target->basic_start);
}

sub compile_view {
    my ($self, $view) = @_;
    return '' unless defined $view;
    return $view unless ref $view;
    if (ref($view) eq 'HASH' && exists $view->{lines}) {
        die "interactive page needs a target-specific view\n"
            if $view->{menu} || $view->{cursor_menu};
        my $program = $self->basic_program;
        $program->clear_screen(10);
        my $line = 20;
        for my $text (@{$view->{lines}}) {
            die "text exceeds target width\n" if length($text) > $self->target->columns;
            $program->print_line($line, uc $text);
            $line += 10;
        }
        return $program->prg;
    }
    return $view->prg if $view->can('prg');
    die "view object cannot produce PRG bytes\n";
}

1;
