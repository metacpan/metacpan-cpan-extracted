package LorePod;
use strict;
use warnings;
use File::Spec;
use JSON::PP ();
use Date::DayOfWeek::Cycle ();
use Date::DayOfWeek::Lore ();

# Builds the POD page for one tradition from its data file (issue #64).
# tools/lore-pod writes the pages, t/28lore-pod.t checks them, and the
# website builder reads the same data. Not installed: it is a tool for
# the people who work on the distribution.

our $VERSION = '2.003';

# 'solomon_grundy' -> 'Date::DayOfWeek::Lore::SolomonGrundy'
sub pod_module {
    my $name = shift;
    return 'Date::DayOfWeek::Lore::' . join '', map { ucfirst } split /_/, $name;
}

# The page's path under a lib directory.
sub pod_file {
    my ( $lib, $name ) = @_;
    ( my $module = pod_module($name) ) =~ s/^Date::DayOfWeek::Lore:://;
    return File::Spec->catfile( $lib, 'Date', 'DayOfWeek', 'Lore', "$module.pod" );
}

# Text for a POD paragraph: the characters POD treats as markup become
# entities, and a paragraph cannot start with '='.
sub _esc {
    my $s = defined $_[0] ? $_[0] : '';
    my %entity = ( '<' => 'E<lt>', '>' => 'E<gt>', '|' => 'E<verbar>' );
    $s =~ s/([<>|])/$entity{$1}/g;
    $s =~ s/^=/E<61>/mg;
    $s =~ s/\s+/ /g;
    $s =~ s/^ | $//g;
    return $s;
}

# A block of code or verbatim text, indented four spaces.
sub _verbatim {
    my $text = shift;
    my @lines = split /\n/, $text, -1;
    return join( "\n", map { length $_ ? "    $_" : '' } @lines ) . "\n";
}

# 'Some text' without its closing full stop, so we can add our own.
sub _bare {
    my $s = _esc(shift);
    $s =~ s/[.]+$//;
    return $s;
}

sub _perl_quote {
    my $s = shift;
    $s =~ s/([\\'])/\\$1/g;
    return "'$s'";
}

# The weekday (or other cycle) positions in order, with split halves
# after the position they replace, then anything else sorted.
sub row_order {
    my ($data) = @_;
    my $cycle = $data->{cycle} || 'weekday';
    my @positions = @{ Date::DayOfWeek::Lore::_positions($cycle) || [] };
    my %splits = %{ $data->{splits} || {} };
    my @order;
    for my $p (@positions) {
        if ( $splits{$p} ) { push @order, @{ $splits{$p} }{qw( before after )} }
        else               { push @order, $p }
    }
    my %seen = map { $_ => 1 } @order;
    return ( @order, grep { !$seen{$_} } sort keys %{ $data->{rows} } );
}

# A row as a list of plain lines (no escaping). A line of text is one line;
# a list of lines is one line each; a hash gives its text, then its other
# fields as 'name: value'. A hash keyed by an option's values gives
# 'value: text' for each value. The website builder uses this too.
sub row_lines {
    my ( $row, $data ) = @_;
    return () unless defined $row;
    return ($row) unless ref $row;
    return @$row if ref $row eq 'ARRAY';

    my %by_value;
    for my $o ( keys %{ $data->{options} || {} } ) { $by_value{$_} = 1 for @{ $data->{options}{$o} } }
    my @keys;
    push @keys, 'text' if exists $row->{text};
    my @option_keys = grep { $by_value{$_} } sort keys %$row;
    # option values in the order the tradition declares them
    my @declared = map { @$_ } map { $data->{options}{$_} } sort keys %{ $data->{options} || {} };
    my %pos; @pos{@declared} = ( 0 .. $#declared );
    @option_keys = sort { $pos{$a} <=> $pos{$b} } @option_keys;
    push @keys, @option_keys;
    push @keys, grep { $_ ne 'text' && !$by_value{$_} } sort keys %$row;

    my @out;
    for my $k (@keys) {
        my $v = $row->{$k};
        if ( $k eq 'text' ) { push @out, row_lines( $v, $data ); next }
        my @inner = row_lines( $v, $data );
        next unless @inner;
        $inner[0] = $k . ': ' . $inner[0];
        push @out, @inner;
    }
    return @out;
}

# The same, as escaped POD paragraphs.
sub _row_paragraphs {
    my ( $row, $data ) = @_;
    return map { _esc($_) } row_lines( $row, $data );
}

# The text lore() gives for a row, for the SYNOPSIS comment: the example's own text.

sub _source_item {
    my $s = shift;
    my $label = defined $s->{url} ? $s->{url} : $s->{citation};
    my $head = defined $s->{url} && $s->{url} !~ /[<>|\s]/ ? "L<$s->{url}>" : _esc($label);
    my @facts;
    push @facts, 'Grade ' . $s->{grade} . '.' if defined $s->{grade};
    if ( exists $s->{opened} ) {
        my $o = $s->{opened};
        push @facts, ( ( JSON::PP::is_bool($o) ? $o : $o && $o ne '0' ) ? 'Opened.' : 'Not opened.' );
    }
    push @facts, _esc( $s->{note} ) . ( $s->{note} =~ /[.!?]$/ ? '' : '.' ) if defined $s->{note};
    return ( $head, join( ' ', @facts ) );
}

sub _sources_block {
    my $sources = shift;
    my @out = ( "=over 4\n" );
    for my $s (@$sources) {
        my ( $head, $facts ) = _source_item($s);
        push @out, "=item $head\n";
        push @out, "$facts\n" if length $facts;
    }
    push @out, "=back\n";
    return @out;
}

sub render {
    my $data = shift;
    my $name   = $data->{name};
    my $module = pod_module($name);
    my @p;

    push @p, "=encoding utf8\n";
    push @p, "=for comment Made by tools/lore-pod from the data file $name.json. Do not edit this page; change the data file and run tools/lore-pod --write.\n";
    push @p, "=head1 NAME\n";
    push @p, "$module - " . _esc( $data->{title} ) . "\n";

    # SYNOPSIS: one print per example
    push @p, "=head1 SYNOPSIS\n";
    my @code = ( "use Date::DayOfWeek qw( lore );", '' );
    my @examples = @{ $data->{examples} || [] };
    my $calls = sub {
        my $e = shift;
        my ( $y, $m, $d ) = split /-/, $e->{date};
        my @args = ( $d + 0, $m + 0, $y + 0, _perl_quote($name) );
        my $opts = $e->{options} || {};
        push @args, "$_ => " . _perl_quote( $opts->{$_} ) for sort keys %$opts;
        push @args, 'variant => ' . _perl_quote( $e->{variant} ) if defined $e->{variant};
        return 'print lore( ' . join( ', ', @args ) . ' ), "\n";';
    };
    if (@examples) {
        my @calls = map { $calls->($_) } @examples;
        my ($width) = sort { $b <=> $a } map { length } @calls;
        push @code, map { sprintf( '%-*s  # %s', $width, $calls[$_], $examples[$_]{text} ) } 0 .. $#examples;
    }
    else {
        push @code, 'print lore( 21, 12, 2026, ' . _perl_quote($name) . " ), \"\\n\";";
    }
    push @p, _verbatim( join "\n", @code );

    # DESCRIPTION
    push @p, "=head1 DESCRIPTION\n";
    push @p, _esc( $data->{summary} ) . "\n" if defined $data->{summary};
    if ( defined $data->{about} ) {
        for my $para ( split /\n\s*\n/, $data->{about} ) {
            push @p, _esc($para) . "\n";
        }
    }
    my @facts;
    push @facts, 'Region: ' . _bare( $data->{region} ) . '.' if defined $data->{region};
    push @facts, 'Era: ' . _bare( $data->{era} ) . '.'       if defined $data->{era};
    push @facts, 'Cycle: ' . _bare( $data->{cycle} ) . '.'   if defined $data->{cycle} && $data->{cycle} ne 'weekday';
    push @p, join( ' ', @facts ) . "\n" if @facts;
    push @p, _esc( $data->{notes} ) . "\n" if defined $data->{notes};
    push @p, _esc( $data->{title} ) . ".\n" unless defined $data->{summary} || defined $data->{about} || @facts || defined $data->{notes};

    # THE TEXT
    if ( defined $data->{full_text} ) {
        push @p, "=head1 THE TEXT\n";
        push @p, _verbatim( $data->{full_text} );
    }

    # DAYS
    my @row_keys = grep { exists $data->{rows}{$_} } row_order($data);
    my @conditions = @{ $data->{conditions} || [] };
    if ( @row_keys || @conditions ) {
        push @p, "=head1 DAYS\n";
    }
    if (@row_keys) {
        push @p, "=over 4\n";
        for my $key (@row_keys) {
            push @p, "=item $key\n";
            push @p, map {"$_\n"} _row_paragraphs( $data->{rows}{$key}, $data );
        }
        push @p, "=back\n";
    }
    if (@conditions) {
        push @p, "These apply on particular dates, and beat the day's row:\n";
        push @p, "=over 4\n";
        for my $c (@conditions) {
            my @when = ( $c->{weekday} );
            push @when, 'the ' . $c->{day} . 'th'        if defined $c->{day};
            push @when, 'month ' . $c->{month}           if defined $c->{month};
            push @when, 'number ' . $c->{nth} . ' in the month' if defined $c->{nth};
            push @p, '=item ' . _esc( join ', ', @when ) . "\n";
            push @p, map {"$_\n"} _row_paragraphs( $c->{text}, $data );
        }
        push @p, "=back\n";
    }

    # OPTIONS AND VARIANTS
    my $options  = $data->{options}  || {};
    my $splits   = $data->{splits}   || {};
    my $variants = $data->{variants} || {};
    if ( %$options || %$splits || %$variants ) {
        push @p, "=head1 OPTIONS AND VARIANTS\n";
        if (%$options) {
            push @p, "=head2 Options\n";
            push @p, "Give an option after the name of the tradition. Without it, every choice comes back.\n";
            push @p, "=over 4\n";
            for my $o ( sort keys %$options ) {
                push @p, "=item $o: " . join( ', ', map { _esc($_) } @{ $options->{$o} } ) . "\n";
            }
            push @p, "=back\n";
        }
        if (%$splits) {
            push @p, "=head2 Hour\n";
            push @p, "These days are split at an hour. Pass C<< hour => N >> to get one half.\n";
            push @p, "=over 4\n";
            for my $day ( sort keys %$splits ) {
                my $s = $splits->{$day};
                push @p, "=item $day\n";
                push @p, "Before $s->{hour}:00 it is $s->{before}. From $s->{hour}:00 it is $s->{after}.\n";
            }
            push @p, "=back\n";
        }
        if (%$variants) {
            push @p, "=head2 Variants\n";
            push @p, "Give a variant as C<< variant => NAME >>. A variant has its own rows.\n";
            push @p, "=over 4\n";
            for my $v ( sort keys %$variants ) {
                my $var = $variants->{$v};
                push @p, "=item $v\n";
                push @p, ( defined $var->{title} ? _esc( $var->{title} ) : "The $v variant" ) . "\n";
                push @p, _esc( $var->{summary} ) . "\n" if defined $var->{summary};
                my %as = ( %$data, rows => $var->{rows} );
                for my $key ( row_order( \%as ) ) {
                    next unless exists $var->{rows}{$key};
                    my @para = _row_paragraphs( $var->{rows}{$key}, $data );
                    next unless @para;
                    $para[0] = "$key: $para[0]";
                    push @p, map {"$_\n"} @para;
                }
                push @p, _verbatim( $var->{full_text} ) if defined $var->{full_text};
                push @p, _esc( $var->{notes} ) . "\n" if defined $var->{notes};
                if ( $var->{sources} ) {
                    for my $s ( @{ $var->{sources} } ) {
                        my ( $head, $facts ) = _source_item($s);
                        push @p, join( ' ', grep { length } $head . '.', $facts ) . "\n";
                    }
                }
                if ( exists $var->{verified} ) {
                    push @p, ( _true( $var->{verified} )
                        ? 'The wording of this variant is verified against an opened source of grade A or B.'
                        : 'The wording of this variant is not verified against an opened source of grade A or B.' ) . "\n";
                }
            }
            push @p, "=back\n";
        }
    }

    # SOURCES
    push @p, "=head1 SOURCES\n";
    push @p, ( _true( $data->{verified} )
        ? 'The wording is verified against an opened source of grade A or B.'
        : 'The wording is not verified against an opened source of grade A or B.' ) . "\n";
    push @p, "Every source found is listed, reliable or not. Grade A is a scholarly or period source that was read. Grade B is a secondary source that names its own sources. Grade C is a popular site, a pointer and not proof.\n";
    push @p, _sources_block( $data->{sources} || [] );

    push @p, "=head1 SEE ALSO\n";
    push @p, "L<Date::DayOfWeek::Lore>, L<Date::DayOfWeek>, L<Date::DayOfWeek::Lore::Authoring>\n";

    push @p, "=head1 AUTHOR\n";
    push @p, "Rich Bowen (rbowen\@rcbowen.com)\n";

    push @p, "=head1 LICENSE\n";
    push @p, "Copyright 2001-2026 Rich Bowen.\n";
    push @p, <<'LICENSE';
Licensed under the Apache License, Version 2.0 (the "License"); you may
not use this file except in compliance with the License. You may obtain a
copy of the License in the F<LICENSE> file, or at
L<https://www.apache.org/licenses/LICENSE-2.0>.

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS, WITHOUT
WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the
License for the specific language governing permissions and limitations
under the License.
LICENSE
    push @p, "=cut\n";

    return join( "\n", @p );
}

sub _true {
    my $v = shift;
    return 0 unless defined $v;
    return JSON::PP::is_bool($v) ? ( $v ? 1 : 0 ) : ( $v ? 1 : 0 );
}

1;
