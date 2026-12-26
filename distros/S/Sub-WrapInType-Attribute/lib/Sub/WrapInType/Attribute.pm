package Sub::WrapInType::Attribute;
use v5.24.0;
use strict;
use warnings;

our $VERSION = "v0.21.0";

use Attribute::Handlers;
use B::Hooks::EndOfScope;
use Sub::WrapInType ();
use Sub::Util ();
use attributes;
use namespace::autoclean;

my $DEFAULT_CHECK = !!($ENV{SUB_WRAPINTYPE_ATTRIBUTE_CHECK} // 1);
my %CHECK;
my @INSTALL_ARGS;

sub import {
    my $class = shift;
    my %args = @_;

    my $pkg = $args{pkg} ? $args{pkg} : scalar caller;
    $CHECK{$pkg} = !!$args{check} if exists $args{check};
    {
        # allow importing package to use attribute
        no strict qw(refs);
        _install_attribute_handler($pkg);
        *{"${pkg}::_ATTR_CODE_WrapSub"} = $class->can('WrapSub');
        *{"${pkg}::_ATTR_CODE_WrapMethod"} = $class->can('WrapMethod');
    }

    on_scope_end { _install_declared() };
    return;
}

my %HANDLER;

sub _install_attribute_handler {
    my ($pkg) = @_;
    my $handler = \&Attribute::Handlers::UNIVERSAL::MODIFY_CODE_ATTRIBUTES;
    my $own = $pkg->can('MODIFY_CODE_ATTRIBUTES') // $handler;
    return if $HANDLER{$own} && $own != $handler; # imported again

    # A package may have its own handler, which keeps receiving the other attributes
    my $installed = $own == $handler ? $handler : sub {
        my ($target, $code, @attrs) = @_;
        my @ours = grep { /\AWrap(?:Sub|Method)\b/ } @attrs;
        my @others = grep { !/\AWrap(?:Sub|Method)\b/ } @attrs;
        unless (@ours) {
            @_ = ($target, $code, @others);
            goto &$own; # it sees the same caller as without this module
        }
        @others = $own->($target, $code, @others) if @others;
        @_ = ($target, $code, @ours, @others);
        goto &$handler; # it reads the place of the declaration from its caller
    };
    $HANDLER{$installed} = 1;

    no strict qw(refs);
    no warnings qw(redefine);
    *{"${pkg}::MODIFY_CODE_ATTRIBUTES"} = $installed;
    return;
}

sub _install_declared {
    while (my $args = shift @INSTALL_ARGS) {
        __PACKAGE__->_install(@$args);
    }
    return;
}

sub _declare {
    my ($declared) = @_;
    push @INSTALL_ARGS => $declared;

    on_scope_end {
        my (undef, undef, undef, $code) = @$declared;
        # A forward declaration has no body yet, and waits for the scope of the import
        return unless defined &$code;
        my @rest = grep { $_ != $declared } @INSTALL_ARGS;
        return if @rest == @INSTALL_ARGS; # installed by the scope of the import
        @INSTALL_ARGS = @rest;
        __PACKAGE__->_install(@$declared);
    };
    return;
}

sub WrapSub :ATTR(CODE,BEGIN) {
    my ($pkg, @args) = @_;

    my $opts = {
        check => $CHECK{$pkg} // $DEFAULT_CHECK,
        skip_invocant => 0,
    };
    _declare([$opts, $pkg, @args]);
    return;
}

sub WrapMethod :ATTR(CODE,BEGIN) {
    my ($pkg, @args) = @_;

    my $opts = {
        check => $CHECK{$pkg} // $DEFAULT_CHECK,
        skip_invocant => 1,
    };
    _declare([$opts, $pkg, @args]);
    return;
}

sub _install {
    my $class = shift;
    my ($options, $pkg, $symbol, $code, $attr, $data) = @_;

    my $typed_code = Sub::WrapInType->new(
        params  => $data->[0],
        isa     => $data->[1],
        code    => $code,
        options => $options,
    );

    if (my @attr = attributes::get($code)) {
        no warnings qw(misc);
        attributes->import($pkg, $typed_code, @attr);
    }

    my $prototype = Sub::Util::prototype($code);
    Sub::Util::set_prototype($prototype, $typed_code);
    Sub::Util::set_subname(Sub::Util::subname($code), $typed_code);

    {
        no strict qw(refs);
        no warnings qw(redefine);
        *$symbol = $typed_code;
    }
    return;
}

1;
__END__

=encoding utf-8

=head1 NAME

Sub::WrapInType::Attribute - attribute for Sub::WrapInType

=head1 SYNOPSIS

    use Sub::WrapInType::Attribute;
    use Types::Standard -types;

    sub hello :WrapSub([Str] => Str) {
        my $message = shift;
        return "HELLO $message";
    }

    hello('world!!'); # => HELLO world!!
    my $code = \&hello; # => Sub::WrapInType object

=head1 DESCRIPTION

This module provides attribute for Sub::WrapInType, which makes it easier to check during the compilation phase.

=head1 ATTRIBUTES

=head2 :WrapSub(\@parameter_types, $return_type)

The C<:WrapSub> code attribute performs C<Sub::WrapInType#wrap_sub> on the subroutine that specified this attribute.

=head2 :WrapMethod(\@parameter_types, $return_type)

The C<:WrapMethod> code attribute performs C<Sub::WrapInType#wrap_method> on the subroutine that specified this attribute.

=head1 SEE ALSO

L<Sub::WrapInType>

=head1 LICENSE

Copyright (C) kfly8.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=head1 AUTHOR

kfly8 E<lt>kfly@cpan.orgE<gt>

=cut

