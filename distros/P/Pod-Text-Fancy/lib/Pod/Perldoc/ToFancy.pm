package Pod::Perldoc::ToFancy;
use v5.14;
use warnings;

our $VERSION = "0.03";

# Modeled after Pod::Perldoc::ToTerm (Pod-Perldoc 3.28).

use parent 'Pod::Perldoc::BaseTo';

use Pod::Text::Fancy ();

sub is_pageable        { 1 }
sub write_with_binmode { 0 }
sub output_extension   { 'txt' }

sub new { return bless {}, ref($_[0]) || $_[0] }

sub alt      { shift->_perldoc_elem('alt'     , @_) }
sub indent   { shift->_perldoc_elem('indent'  , @_) }
sub loose    { shift->_perldoc_elem('loose'   , @_) }
sub quotes   { shift->_perldoc_elem('quotes'  , @_) }
sub sentence { shift->_perldoc_elem('sentence', @_) }
sub theme    { shift->_perldoc_elem('_theme'  , @_) }
sub mode     { shift->_perldoc_elem('_mode'   , @_) }
sub base     { shift->_perldoc_elem('_base'   , @_) }
sub wall     { shift->_perldoc_elem('_wall'   , @_) }

# -w colormap:label=spec, repeatable.
sub colormap {
    my ($self, $value) = @_;
    my ($label, $spec) = split /=/, $value, 2;
    $self->{_colormap}{$label} = $spec;
}

# Width given by the user (-w width or MANWIDTH) is the desired line
# length, which run-in may exceed.  Terminal width is a physical limit,
# so leave room for run-in.
sub width {
    my $self = shift;
    return $self->_perldoc_elem('width', @_) if @_;
    $self->_perldoc_elem('width')
        || $self->_get_columns_from_manwidth
        || do {
            my $cols = $self->_get_columns_from_stty;
            $cols ? $cols - Pod::Text::Fancy->runin : 0;
        }
        || $self->_get_default_width;
}

# An explicit theme is always used, unless NO_COLOR is set
# (no-color.org).  The default theme quiet is used only on a terminal.
sub _theme_to_use {
    my $self = shift;
    return 'none' if defined $ENV{NO_COLOR} and $ENV{NO_COLOR} ne '';
    return $self->{_theme} if defined $self->{_theme};
    return 'none' if !$ENV{TERM} or $ENV{TERM} eq 'dumb';
    return 'none' unless $self->_stdout_is_tty;
    return 'quiet';
}

sub _stdout_is_tty { -t STDOUT }

# Options passed to Pod::Text::Fancy->new.
sub fancy_options {
    my $self = shift;
    my %opt = map { $_ => $self->{$_} } grep { !/^_/ } keys %$self;
    $opt{width} = $self->width;
    $opt{theme} = $self->_theme_to_use;
    $opt{mode} = $self->{_mode} if defined $self->{_mode};
    $opt{base} = $self->{_base} if defined $self->{_base};
    $opt{wall} = $self->{_wall} if defined $self->{_wall};
    $opt{colormap} = { %{ $self->{_colormap} // {} } };
    return \%opt;
}

sub pager_configuration {
    my ($self, $pager, $perldoc) = @_;
    return if $perldoc->is_mswin32 || $perldoc->is_dos;
    if ($pager =~ /less/) {
        $self->_maybe_modify_environment('LESS');
    } elsif ($pager =~ /more/) {
        $self->_maybe_modify_environment('MORE');
    }
    return;
}

sub _maybe_modify_environment {
    my ($self, $name) = @_;
    $ENV{$name} = '-R' unless defined $ENV{$name};
}

sub _get_stty { `stty -a` }

sub _get_columns_from_stty {
    my $output = $_[0]->_get_stty // '';
    return $1 if $output =~ /\bcolumns\s+(\d+)/;
    return $1 if $output =~ /;\s*(\d+)\s+columns;/;
    return 0;
}

sub _get_columns_from_manwidth {
    my $self = shift;
    my $w = $ENV{MANWIDTH};
    return 0 unless defined $w;
    unless ($w =~ /\A\d+\z/ and $w > 0) {
        $self->warn("Ignoring invalid MANWIDTH ($w)\n");
        return 0;
    }
    return $w;
}

sub _get_default_width { 76 }

sub parse_from_file {
    my $self = shift;
    my %opt = %{ $self->fancy_options };
    Pod::Text::Fancy->new(%opt)->parse_from_file(@_);
}

1;
__END__

=encoding utf-8

=head1 NAME

Pod::Perldoc::ToFancy - render POD with Pod::Text::Fancy for perldoc

=head1 SYNOPSIS

    perldoc -o fancy Some::Module
    PERLDOC="-o fancy" perldoc Some::Module

=head1 DESCRIPTION

This is the formatter class used by C<perldoc -o fancy>.  It calls
L<Pod::Text::Fancy>, in the same way as L<Pod::Perldoc::ToTerm> calls
L<Pod::Text::Termcap>, on which this module is modeled.

=head2 Width

The width is decided in this order:

=over 4

=item 1. C<-w width:I<N>>

=item 2. C<MANWIDTH> environment variable

=item 3. Terminal columns given by L<stty(1)>, minus run-in width (4)

=item 4. 76

=back

The width given by the user is taken as the desired line length, which
hung characters may exceed by up to 4 columns.  The terminal columns
are a physical limit, so room for them is reserved.

=head2 Decoration

Without C<-w theme>, the default theme C<quiet> is used when the
standard output is a terminal and C<TERM> is set and not C<dumb>;
otherwise the output is not decorated.

A theme given by C<-w theme:I<name>> is always used, even when the
output is not a terminal.  Use C<-w theme:none> to turn off decoration.

The colors are for a light or a dark terminal, by the background in
C<TERM_BGCOLOR>, unless C<-w mode:light> or C<-w mode:dark> is given.
See B<mode> in L<Pod::Text::Fancy/OPTIONS>.

When the C<NO_COLOR> environment variable is set to a non-empty value,
the output is not decorated in either case.

When the pager is B<less> or B<more>, C<-R> is set in C<LESS> or
C<MORE> unless it is already defined.

=head2 Options

C<-w> accepts the options of L<Pod::Text> (C<alt>, C<indent>, C<loose>,
C<quotes>, C<sentence>, C<width>) and of L<Pod::Text::Fancy>
(C<theme>, C<mode>, C<base>, C<wall>, C<colormap>).  C<colormap> takes
C<I<label>=I<spec>> and can be repeated.

=head1 SEE ALSO

L<Pod::Text::Fancy>, L<Pod::Perldoc>, L<Pod::Perldoc::ToTerm>

=head1 AUTHOR

Kazumasa Utashiro

=head1 LICENSE

Copyright © 2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=cut
