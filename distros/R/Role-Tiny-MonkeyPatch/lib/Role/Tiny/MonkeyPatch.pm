package Role::Tiny::MonkeyPatch;
# ABSTRACT: monkey patch roles into existing classes

use strict;
use warnings;
use Role::Tiny ();
use Carp qw(carp croak);

sub monkey_patch_roles {
    my $class = ref $_[0] || $_[0] || '';
    # -----------------------------------------
    # shameless copy paste from Mojo::Util
    # -----------------------------------------

    croak "'$class' does not look like a class name"
        unless $class =~ /\A\w+(?:::\w+)*\z/;
    croak "Could not load class $class: $@"
        unless $class->can('new') || eval "require $class; 1";

    if ($class->can('with_roles')) {
        carp "$class already has a with_roles method";
        return;
    }

    no strict 'refs';
    *{"${class}::with_roles"} = \&with_roles;
}

sub with_roles {
    my ($self, @roles) = @_;
    my $class = ref $self || $self;
    s/\A\+/${class}::Role::/ for @roles;    # @roles is a copy

    return ref $self
        ? Role::Tiny->apply_roles_to_object($self, @roles)
        : Role::Tiny->create_class_with_roles($class, @roles);
}

sub import {
    my (undef, @packages) = @_;
    my $caller = caller;
    {
        no strict 'refs';
        *{"${caller}::monkey_patch_roles"} = \&monkey_patch_roles;
    }
    monkey_patch_roles($_) for @packages;
}

1;

=pod

=head1 Role::Tiny::MonkeyPatch

=head2 NAME

Role::Tiny::MonkeyPatch - monkeypatch roles into existing classes

=head2 SYNOPSIS

    use Role::Tiny::MonkeyPatch qw/Some::Existing::Class/;

    my $something = Some::Existing::Class->new->with_roles('+Some::Role');

    $something->some_method_provided_by_role

or

    use Role::Tiny::MonkeyPatch;

    my $something = Some::Existing::Class->new;

    monkey_patch_roles($something);

    $something->some_method_provided_by_role

or

    use Role::Tiny::MonkeyPatch;

    monkey_patch_roles(Some::Existing::Class);

    my $something = Some::Existing::Class->new;

    $something->some_method_provided_by_role


=head2 DESCRIPTION

Role::Tiny::MonkeyPatch monkey patches Role::Tiny-based roles onto existing modules

=head2 FUNCTIONS

Role::Tiny::MonkeyPatch exports only one function

=head3 monkey_patch_roles

    monkey_patch_roles(Some::Class);

or 

    my $obj = Some::Class->new;
    monkey_patch_roles($obj);

monkey patch roles onto an existing class or object

=head2 CAVEATS AND NOTES

Be aware that Mojo::Base roles only work on hash-based classes

=head2 SEE ALSO

=over

=item Role::Tiny

=item Mojo::Util

=back

=head2 AUTHORS

Simone Cesano

=head2 COPYRIGHT AND LICENSE

This software is copyright (c) 2023 by Simone Cesano.

This is free software; you can redistribute it and/or modify it under the same terms as the Perl 5 programming language system itself.
