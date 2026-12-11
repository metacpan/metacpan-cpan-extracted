package DBIx::QuickORM::Type::DateTime::Lazy;
use strict;
use warnings;

our $VERSION = '0.000037';

use Scalar::Util qw/blessed/;

use overload(
    '""'   => sub { $_[0]->string },
    'bool' => sub { 1 },
    '<=>'  => \&_compare,
    'cmp'  => \&_compare,
);

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Type::DateTime::Lazy - A DateTime built on first use.

=head1 DESCRIPTION

L<DBIx::QuickORM::Type::DateTime> inflates values to this class. A lazy value
holds the value as the database returned it, and builds the L<DateTime> the
first time one is needed.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $at   = $ann->field('created');           # nothing parsed yet
    my $year = $at->datetime_ref->year;          # builds the DateTime once
    my $next = $at->datetime->add(days => 1);    # a copy to change
    my $text = "$at";                            # 2024-02-03T04:05:06+00:00
    my $past = $at < DateTime->now;              # compares as DateTime does

B<NOTES:>

=over 4

=item 1.

Comparisons (C<==>, C<< < >>, C<eq>, C<lt>, C<sort>, ...) accept a DateTime or another lazy value. Comparing with anything else croaks.

=item 2.

If the DateTime is on the left, DateTime runs its own comparison, which croaks. Put the lazy value first.

=item 3.

A lazy value stringifies to what C<string()> returns, and is always true.

=item 4.

Every reader of a row shares one lazy value, so never change the DateTime C<datetime_ref()> returns.

=item 5.

A lazy value is a blessed closure, so dumps show only a code reference.

=item 6.

If the text does not parse, building the DateTime croaks. Fetching the row does not.

=back

=head1 ATTRIBUTES AND METHODS

=over 4

=item $lazy = DBIx::QuickORM::Type::DateTime::Lazy->new(\&build, $kind)

Returns a lazy value that calls C<\&build> to make its DateTime, once, the
first time the DateTime is needed.

B<Arguments:>

=over 4

=item 1.

\&build - Required: A code reference that returns the DateTime. L<DateTime> is loaded before it runs.

=item 2.

$kind - Required: C<date>, C<timestamp>, or C<timestamptz>. The kind picks the form C<string()> returns.

=back

    package My::Type::Compact;    # dates stored as 20240203
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';
    use DBIx::QuickORM::Type::DateTime::Lazy;

    sub inflate {
        my ($class, $raw, $field, $conn) = @_;
        return DBIx::QuickORM::Type::DateTime::Lazy->new(
            sub {
                my ($y, $m, $d) = unpack('A4 A2 A2', $raw);
                return DateTime->new(
                    year  => $y,
                    month => $m,
                    day   => $d,
                );
            },
            'date',
        );
    }

    sub deflate {
        my ($class, $value, $field, $conn) = @_;
        $value = $value->datetime_ref if $value->isa('DBIx::QuickORM::Type::DateTime::Lazy');
        return $value->ymd('');
    }

    # share one lazy value, since dclone cannot copy it
    sub inflated_is_immutable_for_cache { 1 }

B<NOTES:>

=over 4

=item 1.

The default C<clone_inflated()> croaks on a lazy value, so a type that inflates to one must make C<inflated_is_immutable_for_cache()> return true.

=back

=back

=cut

sub new {
    my $class = shift;
    my ($build, $kind) = @_;

    my $dt;
    my $value = sub {
        return $kind if $_[0];
        return $dt   if defined $dt;
        { local $@; require DateTime }
        return $dt = $build->();
    };
    return bless($value, $class);
}

=pod

=over 4

=item $dt = $lazy->datetime

Returns a copy of the DateTime, which you are free to change.

    my $tomorrow = $at->datetime->add(days => 1);    # $at is unchanged

=item $dt = $lazy->datetime_ref

Returns the DateTime itself, not a copy. Use it only to read the value.

    my $month = $at->datetime_ref->month;

B<NOTES:>

=over 4

=item 1.

Changing the returned DateTime changes the value for every reader of the row.

=back

=back

=cut

sub datetime     { $_[0]->()->clone }
sub datetime_ref { $_[0]->() }

=pod

=over 4

=item $text = $lazy->string

Returns the value in ISO 8601, for display. The ORM never sends this text to
the database.

    use DateTime;

    my $dt = DateTime->new(
        year       => 2024,
        month      => 2,
        day        => 3,
        hour       => 4,
        minute     => 5,
        second     => 6,
        nanosecond => 500_000_000,
        time_zone  => '-07:00',
    );

    # a lazy value of the given kind over $dt
    my $lazy = sub {
        DBIx::QuickORM::Type::DateTime::Lazy->new(sub { $dt }, $_[0]);
    };

    my $instant = $lazy->('timestamptz')->string;    # 2024-02-03T04:05:06.5-07:00
    my $stamp   = $lazy->('timestamp')->string;      # 2024-02-03T04:05:06.5
    my $day     = $lazy->('date')->string;           # 2024-02-03

B<NOTES:>

=over 4

=item 1.

Fractional seconds appear only when there are any.

=item 2.

Croaks if the value does not parse, as C<datetime_ref()> does.

=item 3.

If the value is infinite, it returns C<infinity> or C<-infinity>, whatever the
kind. PostgreSQL, DuckDB, and SQLite C<infinity> text parses to an infinite
value.

=back

=back

=cut

sub string {
    my $self = shift;
    my $dt   = $self->();
    return $dt->isa('DateTime::Infinite::Past') ? '-infinity' : 'infinity' if $dt->is_infinite;

    my $kind = $self->('kind');
    return $dt->ymd if $kind eq 'date';

    my $out = $dt->ymd . 'T' . $dt->hms;
    $out .= sprintf('.%09d', $dt->nanosecond) =~ s/0+$//r          if $dt->nanosecond;
    $out .= DateTime::TimeZone->offset_as_string($dt->offset, ':') if $kind eq 'timestamptz';
    return $out;
}

=pod

=over 4

=item $text = $lazy->TO_JSON

Converts the value into ISO 8601 text, as C<TO_JSON()> in
L<DBIx::QuickORM::Type::DateTime> does for the lazy value's kind. JSON
encoders with C<convert_blessed> call it.

    my $json = $at->TO_JSON;    # 2024-02-03T04:05:06Z

B<NOTES:>

=over 4

=item 1.

Croaks if the value does not parse, as C<datetime_ref()> does.

=item 2.

If the value is infinite, it returns C<infinity> or C<-infinity>.

=item 3.

Returns the form from L<DBIx::QuickORM::Type::DateTime>, even when the field's type is a subclass that overrides C<TO_JSON()>. To get the subclass's form, call C<TO_JSON()> on the row.

=back

=back

=cut

sub TO_JSON {
    require DBIx::QuickORM::Type::DateTime;
    return DBIx::QuickORM::Type::DateTime->TO_JSON($_[0]);
}

sub _compare {
    my ($self, $other, $swap) = @_;
    $other = $other->() if blessed($other) && $other->isa(__PACKAGE__);
    my $c = DateTime->compare($self->(), $other);
    return $swap ? -$c : $c;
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
