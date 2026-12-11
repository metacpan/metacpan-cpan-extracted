package Developer::Dashboard::CronSchedule;

our $VERSION = '6.55';

use strict;
use warnings;
use utf8;

# The pure cron machinery for collector schedules: expression parsing
# and matching against the wall clock. This cluster lived in
# CollectorRunner (which keeps thin forwarders for its private names)
# and was extracted so IndicatorStore can ask the display question -
# is this collector inside its running window now - with the same
# parser and matcher the firing loop uses, and no firing state: the
# per-minute de-duplication in CollectorRunner's _cron_due stays
# there, because it belongs to firing, not to matching.

# parse_cron_expression($expr)
# Validates a five-field crontab expression and expands each field into a set
# of matching values, including standard names, lists, ranges and step values.
# Input: cron expression string.
# Output: array reference of five match-set hashes and an empty error string,
# or undef and a visible validation message.
sub parse_cron_expression {
    my ($expr) = @_;
    return ( undef, 'expression is missing' ) if !defined $expr || $expr !~ /\S/;
    return ( undef, 'expression is longer than 256 characters' ) if length($expr) > 256;
    $expr =~ s/\A\s+|\s+\z//g;
    my @specs = split /\s+/, $expr;
    return ( undef, 'expected exactly five fields' ) if @specs != 5;

    my @limits = ( [ 0, 59, {} ], [ 0, 23, {} ], [ 1, 31, {} ],
        [ 1, 12, { JAN => 1, FEB => 2, MAR => 3, APR => 4, MAY => 5, JUN => 6, JUL => 7, AUG => 8, SEP => 9, OCT => 10, NOV => 11, DEC => 12 } ],
        [ 0, 7, { SUN => 0, MON => 1, TUE => 2, WED => 3, THU => 4, FRI => 5, SAT => 6 } ], );
    my @fields;
    for my $index ( 0 .. 4 ) {
        my ( $set, $error ) = parse_cron_field( $specs[$index], @{$limits[$index]} );
        return ( undef, sprintf( 'field %d (%s): %s', $index + 1, $specs[$index], $error ) ) if $error;
        $set->{_wildcard} = $specs[$index] eq '*' ? 1 : 0;
        if ( $index == 4 && delete $set->{7} ) {
            $set->{0} = 1;
        }
        push @fields, $set;
    }
    return ( \@fields, '' );
}

# parse_cron_field($spec, $minimum, $maximum, $names)
# Parses one crontab field and returns its finite set of matching numeric values.
# Input: field string, inclusive numeric bounds, and optional name-to-number map.
# Output: hash reference and empty error string, or undef and validation message.
sub parse_cron_field {
    my ( $spec, $minimum, $maximum, $names ) = @_;
    return ( undef, 'field is empty' ) if !defined $spec || $spec eq '';
    my %values;
    for my $item ( split /,/, $spec, -1 ) {
        return ( undef, 'empty list item' ) if $item eq '';
        my ( $base, $step ) = split m{/}, $item, -1;
        return ( undef, 'multiple step separators' ) if $item =~ m{/.*\/};
        if ( defined $step ) {
            return ( undef, 'step must be a positive integer' )
              if length($step) > 4 || $step !~ /\A\d+\z/ || $step < 1;
        }
        else {
            $step = 1;
        }

        my ( $start, $end );
        if ( $base eq '*' ) {
            ( $start, $end ) = ( $minimum, $maximum );
        }
        elsif ( $base =~ /\A([^,-]+)-([^,-]+)\z/ ) {
            ( $start, $end ) = ( cron_value( $1, $names ), cron_value( $2, $names ) );
            return ( undef, 'range endpoint is not a valid number or name' ) if !defined $start || !defined $end;
            return ( undef, 'range start exceeds range end' ) if $start > $end;
        }
        else {
            $start = cron_value( $base, $names );
            return ( undef, 'value is not a valid number or name' ) if !defined $start;
            # Wildcards and ranges were handled above, so a slash remaining
            # here can only be an invalid scalar step (for example, 5/2).
            return ( undef, 'a step requires a wildcard or range' ) if $item =~ m{/};
            $end = $start;
        }

        return ( undef, 'value is outside the field limits' ) if $start < $minimum || $end > $maximum;
        for ( my $value = $start; $value <= $end; $value += $step ) {
            $values{$value} = 1;
        }
    }
    return ( \%values, '' );
}

# cron_value($token, $names)
# Resolves a numeric token or case-insensitive crontab name.
# Input: field token and optional name-to-number hash reference.
# Output: numeric value, or undef when the token is invalid.
sub cron_value {
    my ( $token, $names ) = @_;
    return 0 + $token if defined($token) && length($token) <= 3 && $token =~ /\A\d+\z/;
    return undef if ref($names) ne 'HASH';
    return $names->{ uc($token // '') };
}

# cron_wday_normalize($spec)
# Aliases crontab's weekday value 7 to 0 (Sunday) in numeric lists.
# Input: weekday field string, possibly undefined.
# Output: weekday string with each bare 7 token normalized to 0.
sub cron_wday_normalize {
    my ($spec) = @_;
    return $spec if !defined $spec;
    return join( ',', map { $_ eq '7' ? '0' : $_ } split /,/, $spec );
}

# cron_match($spec, $value, $minimum, $maximum, $names)
# Matches one cron field by parsing its numeric, name, range or step syntax.
# Input: field string, numeric value, optional inclusive bounds, and name map.
# Output: boolean match flag.
sub cron_match {
    my ( $spec, $value, $minimum, $maximum, $names ) = @_;
    $minimum = 0 if !defined $minimum;
    $maximum = 60 if !defined $maximum;
    return 0 if !defined($value) || length($value) > 3 || $value !~ /\A\d+\z/ || $value < $minimum || $value > $maximum;
    return 1 if !defined($spec) || $spec eq '' || $spec eq '*';
    my ( $values, $error ) = parse_cron_field( $spec, $minimum, $maximum, $names );
    return 0 if $error;
    return $values->{$value} ? 1 : 0;
}

# cron_fields_match_now($fields)
# Matches a parsed cron expression against the current local minute.
# Input: fields array reference from parse_cron_expression.
# Output: boolean true when the current minute is inside the window.
sub cron_fields_match_now {
    my ($fields) = @_;
    return 0 if ref($fields) ne 'ARRAY';
    my @now = localtime();
    return 0 if !$fields->[0]{ $now[1] };
    return 0 if !$fields->[1]{ $now[2] };
    return 0 if !$fields->[3]{ $now[4] + 1 };

    my $day_of_month_matches = $fields->[2]{ $now[3] } ? 1 : 0;
    my $day_of_week_matches  = $fields->[4]{ $now[6] } ? 1 : 0;
    my $dom_is_wildcard = $fields->[2]{_wildcard} ? 1 : 0;
    my $dow_is_wildcard = $fields->[4]{_wildcard} ? 1 : 0;
    my $day_matches = $dom_is_wildcard && $dow_is_wildcard
      ? 1
      : $dom_is_wildcard
        ? $day_of_week_matches
        : $dow_is_wildcard
          ? $day_of_month_matches
          : $day_of_month_matches || $day_of_week_matches;
    return $day_matches ? 1 : 0;
}

# cron_expression_matches_now($expr)
# Parses a cron expression and matches it against the current minute.
# A missing or malformed expression never matches.
# Input: cron expression string.
# Output: boolean true when the current minute is inside the window.
sub cron_expression_matches_now {
    my ($expr) = @_;
    my ( $fields, $error ) = parse_cron_expression($expr);
    return 0 if $error;
    return cron_fields_match_now($fields);
}

1;

__END__

=head1 NAME

Developer::Dashboard::CronSchedule - pure cron parsing and matching for collector schedules

=head1 SYNOPSIS

  use Developer::Dashboard::CronSchedule ();

  my ($fields, $error) = Developer::Dashboard::CronSchedule::parse_cron_expression('0 9 * * MON');
  my $inside = Developer::Dashboard::CronSchedule::cron_expression_matches_now('0 9 * * MON');

=head1 DESCRIPTION

Parses five-field crontab expressions (numbers, names, lists, ranges
and steps) into per-field match sets and matches them against the
wall clock. The module is pure: it keeps no state and never decides
whether a job should fire. CollectorRunner uses it for the firing
decision (adding its own per-minute de-duplication), and
IndicatorStore uses it for the display question behind the cron
collector paused indicator - whether the collector is inside its
running window now.

=head1 FUNCTIONS

=head2 parse_cron_expression, parse_cron_field, cron_value, cron_wday_normalize, cron_match

The expression parser cluster: validation and expansion of the five
fields into match sets, with the standard month and weekday names.

=head2 cron_fields_match_now, cron_expression_matches_now

Match a parsed expression, or a raw expression, against the current
local minute. A missing or malformed expression never matches.

=head1 PURPOSE

Parses five-field crontab expressions into per-field match sets and
matches them against the wall clock, as pure functions with no
state. It is the one cron parser and matcher for collector
schedules, shared by the firing loop and the indicator sync.

=head1 WHY IT EXISTS

Extracted from lib/Developer/Dashboard/CollectorRunner.pm (in the
DD-947 forwarder pattern, itself part of DD-641's oversized-module
finding): the parser cluster was confirmed to have zero dependency
on CollectorRunner's instance state before the move. The move was
needed because IndicatorStore must answer the display question -
is this cron collector inside its running window now - with the
same parser the firing loop uses. A second parser in
IndicatorStore would drift from the firing one; a shared module
cannot. CollectorRunner keeps thin one-line forwarders at every
original call site, so nothing outside this module changed, and
the firing de-duplication (the per-minute last_cron_slot state)
stays in CollectorRunner, because it belongs to firing, not to
matching.

=head1 WHEN TO USE

Use this module directly (as plain function calls, no object)
whenever a cron expression needs parsing or matching: the firing
decision in CollectorRunner, the paused-indicator window question
in IndicatorStore, and any future schedule display. Do not copy
the parser elsewhere and do not add firing state here.

=head1 HOW TO USE

Call C<parse_cron_expression($expr)> to validate an expression and
expand it into its five match sets; it returns the fields array
reference and an empty error string, or undef and a visible
validation message, so a malformed expression is rejected loudly
instead of becoming an every-second schedule. Call
C<cron_expression_matches_now($expr)> for the whole question in one
step - parse plus match against the current local minute - or keep
the parsed fields and call C<cron_fields_match_now($fields)> when
matching repeatedly. The remaining functions are the parser's own
building blocks: C<parse_cron_field> expands one field,
C<cron_value> resolves a number or name, C<cron_wday_normalize>
aliases weekday 7 to 0 in lists, and C<cron_match> matches one
field specification against one value.

=head1 WHAT USES IT

lib/Developer/Dashboard/CollectorRunner.pm's forwarder functions
and its C<_cron_due> firing check, lib/Developer/Dashboard/
IndicatorStore.pm's sync plan for the cron paused indicator, and
the cron coverage tests (t/103, t/11, t/14, t/53, t/1018).

=head1 EXAMPLES

Example 1:

  my ( $fields, $error ) = Developer::Dashboard::CronSchedule::parse_cron_expression('0 9 * * MON');
  die $error if $error;
  my $inside = Developer::Dashboard::CronSchedule::cron_fields_match_now($fields);

Example 2:

  my $paused_outside = !Developer::Dashboard::CronSchedule::cron_expression_matches_now( $job->{cron} );

=cut
