package DBIx::QuickORM::Util;
use strict;
use warnings;

our $VERSION = '0.000039';

use Carp qw/croak/;
use Scalar::Util qw/blessed/;

use Importer 'Importer' => qw/import/;
our @EXPORT_OK = qw/croak_at rethrow_at is_marker is_sql load_class/;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Util - Functions shared by the distribution's modules.

=head1 DESCRIPTION

Functions shared by the distribution's modules. They report errors at the line
of the user's code, test for value markers, and load a class by name. This
module is internal to the distribution.

=head1 SYNOPSIS

=for highlighter language=perl

    use DBIx::QuickORM::Util qw/croak_at rethrow_at/;

    sub find_thing {
        my @frame = caller();    # the user's call

        croak_at(\@frame, "find_thing() needs a name") unless @_;

        my $thing = eval { lookup(@_) };
        rethrow_at(\@frame, 'find_thing()', $@) unless $thing;
        return $thing;
    }

=head1 EXPORTS

Each function is exported on request. A module that imports them ends with
C<no Importer;>, so they are not also callable as its methods.

=over 4

=item croak_at(\@frame, $message)

Dies with C<$message>, ending in the file and line of C<\@frame>.

B<Arguments:>

=over 4

=item 1.

\@frame - Required: A frame as C<caller()> returns it. Its file and line are used.

=item 2.

$message - Required: The error, without a trailing newline.

=back

    my @frame = ('main', 'app.pl', 12);
    my $err   = eval { croak_at(\@frame, "Bad value"); 1 } ? '' : $@;    # "Bad value at app.pl line 12.\n"

=item rethrow_at(\@frame, $what, $error)

Dies again with C<$error>, adding a line that names the call and where it was
made.

B<Arguments:>

=over 4

=item 1.

\@frame - Required: A frame as C<caller()> returns it.

=item 2.

$what - Required: The call to name, such as C<'temp_table()'>.

=item 3.

$error - Required: The error caught, usually C<$@>.

=back

    my @frame = ('main', 'app.pl', 12);
    my $err   = eval { rethrow_at(\@frame, 'temp_table()', "No columns at Lib.pm line 40.\n"); 1 } ? '' : $@;
    # "No columns at Lib.pm line 40.\n    (from temp_table() at app.pl line 12)\n"

B<NOTES:>

=over 4

=item 1.

If C<$error> is an exception object, it is rethrown unchanged.

=item 2.

If C<$error> already ends in the frame's location, it is rethrown unchanged,
so nested calls do not repeat the same line.

=back

=item $bool = is_marker($value)

Returns true if C<$value> is a value marker made by C<raw()>, C<inflated()>,
C<binary()>, or C<sql()> (L<DBIx::QuickORM::Value>).

    use DBIx::QuickORM::Value qw/raw sql/;

    my $marked = is_marker(raw('{}'));    # 1
    my $plain  = is_marker('text');       # 0

=item $bool = is_sql($value)

Returns true if C<$value> is an C<sql()> marker.

    my $literal = is_sql(sql('NOW()'));    # 1
    my $other   = is_sql(raw('NOW()'));    # 0

=item $bool = load_class($what, $class)

=item $bool = load_class($what, $class, $missing_ok)

Loads a class and returns true. Croaks with "$what could not be loaded" when it
cannot.

B<Arguments:>

=over 4

=item 1.

$what - Required: What the class is, for the error.

=item 2.

$class - Required: Class name.

=item 3.

$missing_ok - Optional: When true, returns false if the module is not installed. Other load errors still croak.

=back

    my $ok   = load_class('The JSON type', 'DBIx::QuickORM::Type::JSON');
    my $have = load_class('My plugin', 'My::Optional::Plugin', 1);    # 0, because it is not installed

=back

=cut

sub croak_at {
    my ($frame, $msg) = @_;
    die "$msg at $frame->[1] line $frame->[2].\n";
}

sub rethrow_at {
    my ($frame, $what, $err) = @_;

    die $err if ref $err;

    my $at = " at $frame->[1] line $frame->[2].\n";
    die $err if substr($err, -length($at)) eq $at;

    chomp($err);
    die "$err\n    (from $what at $frame->[1] line $frame->[2])\n";
}

sub is_marker { blessed($_[0]) && $_[0]->isa('DBIx::QuickORM::Value') ? 1 : 0 }
sub is_sql    { is_marker($_[0]) && $_[0]->kind eq 'sql'              ? 1 : 0 }

sub load_class {
    my ($what, $class, $missing_ok) = @_;

    (my $file = "$class.pm") =~ s{::}{/}g;
    return 1 if eval { require $file; 1 };
    return 0 if $missing_ok && $@ =~ m/^Can't locate \Q$file\E in \@INC/;
    croak "$what could not be loaded: $@";
}

1;

__END__

=head1 SOURCE

The source code repository for DBIx-QuickORM can be found at
L<https://github.com/exodist/DBIx-QuickORM>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
