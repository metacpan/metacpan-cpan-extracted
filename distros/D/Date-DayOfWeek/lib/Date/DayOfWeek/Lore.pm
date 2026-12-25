package Date::DayOfWeek::Lore;
use strict;
use warnings;
use Carp;
use Storable ();
use Date::DayOfWeek::DataFile qw( find_data_files read_data_file );
use Date::DayOfWeek::Cycle ();

require Exporter;
our @ISA       = qw(Exporter);
our @EXPORT_OK = qw( lore lore_row traditions tradition_info lore_values cycles
    lore_names lore_data validate_lore validate_lore_docs );
our $VERSION   = '2.032';

# Date::DayOfWeek re-exports lore() and the listing functions; errors
# should name the caller's line, not a line in Date::DayOfWeek.
our @CARP_NOT = qw( Date::DayOfWeek );

# Fields traditions() can filter on.
my %FILTER = map { $_ => 1 } qw( name title summary region era cycle verified full_text notes );

# Top-level keys a tradition file may have. variants, options, splits and
# conditions are reserved for the extra inputs (issue #55).
my %REQUIRED = map { $_ => 1 } qw( name title rows sources );
my %OPTIONAL = map { $_ => 1 } qw( summary about examples region era cycle full_text notes
    verified variants options splits conditions );
my %EXAMPLE_KEY = map { $_ => 1 } qw( date text options variant );
my %GRADE    = map { $_ => 1 } qw( A B C );
my %VARIANT_KEY = map { $_ => 1 } qw( rows title summary full_text sources notes verified );

my %cache;

sub lore_names {
    return sort keys %{ find_data_files('Lore') };
}

sub lore_data {
    return Storable::dclone( _tradition( shift, 'lore_data' ) );
}

# The checked data for one tradition, read once and kept. Not a copy:
# callers must not change it.
sub _tradition {
    my ( $name, $function ) = @_;
    croak "$function() needs a tradition name" unless defined $name;
    croak "Tradition names are lower-case letters, digits and underscores, not '$name'"
        unless $name =~ /^[a-z0-9_]+$/;
    return $cache{$name} if $cache{$name};

    my $path = find_data_files('Lore')->{$name};
    if ( !$path ) {
        my @known = lore_names();
        my $near  = _closest( $name, @known );
        croak "No tradition named '$name'. "
            . ( defined $near ? "Did you mean '$near'?" : 'Known: ' . ( join( ', ', @known ) || 'none' ) );
    }
    my $data = read_data_file($path);
    validate_lore( $data, $path, $name );
    return $cache{$name} = $data;
}

# The known name nearest to $name, if it is near enough to be a typo:
# at most 2 edits, or a third of the name's length.
sub _closest {
    my ( $name, @known ) = @_;
    my ( $best, $best_d );
    for my $k (@known) {
        my $d = _edit_distance( $name, $k );
        ( $best, $best_d ) = ( $k, $d ) if !defined $best_d || $d < $best_d;
    }
    my $limit = length($name) / 3;
    $limit = 2 if $limit < 2;
    return defined $best_d && $best_d <= $limit ? $best : undef;
}

# Levenshtein distance
sub _edit_distance {
    my ( $s, $t ) = @_;
    my @prev = 0 .. length $t;
    for my $i ( 1 .. length $s ) {
        my @cur = ($i);
        for my $j ( 1 .. length $t ) {
            my $cost = substr( $s, $i - 1, 1 ) eq substr( $t, $j - 1, 1 ) ? 0 : 1;
            my $best = $prev[$j] + 1;
            $best = $cur[ $j - 1 ] + 1     if $cur[ $j - 1 ] + 1 < $best;
            $best = $prev[ $j - 1 ] + $cost if $prev[ $j - 1 ] + $cost < $best;
            push @cur, $best;
        }
        @prev = @cur;
    }
    return $prev[-1];
}

# --- lore() and the listing functions (issue #54) ---

sub lore {
    my ( $date, $name, $opt ) = _lore_args(@_);
    if ( !defined $name ) {
        my %all;
        for my $n ( lore_names() ) {
            my ($text) = _lookup( _tradition( $n, 'lore' ), $n, $date, {} );
            $all{$n} = $text if defined $text;
        }
        return \%all;
    }
    my ($text) = _lookup( _tradition( $name, 'lore' ), $name, $date, $opt );
    return defined $text ? $text : wantarray ? () : undef;
}

# The text and the row's other fields, for a tradition. lore() gives only
# the text, so that print lore(...) prints only the text (issue #66).
sub lore_row {
    my ( $date, $name, $opt ) = _lore_args(@_);
    croak "lore_row() needs a tradition name" unless defined $name;
    return _lookup( _tradition( $name, 'lore' ), $name, $date, $opt );
}

# ( [day, month, year], name or undef, { options } )
sub _lore_args {
    my @args = @_;
    my @date;
    if ( @args && ref $args[0] ) {
        @date = Date::DayOfWeek::_from_object( shift @args );
    }
    elsif ( @args >= 3 && !grep { !defined || ref || !/^[-+]?\d+$/ } @args[ 0 .. 2 ] ) {
        @date = splice @args, 0, 3;
    }
    elsif ( @args && defined $args[0] && !ref $args[0] && $args[0] =~ /^[-+]?\d/ ) {
        croak "lore() takes a day, month and year, or a date object, or nothing for today, then a tradition name";
    }
    else {
        my ( $d, $m, $y ) = ( localtime(time) )[ 3, 4, 5 ];
        @date = ( $d, $m + 1, $y + 1900 );
    }
    croak "Not a valid date (day, month, year): " . join( ', ', map { Date::DayOfWeek::_show($_) } @date )
        unless Date::DayOfWeek::valid_date(@date);

    # A tradition name comes next if what is left is an odd number of
    # arguments, or if the next one names a tradition.
    my $name;
    $name = shift @args
        if @args % 2
        || ( @args && defined $args[0] && !ref $args[0] && find_data_files('Lore')->{ $args[0] } );
    croak "lore() options need a tradition name" if @args && !defined $name;
    croak "lore() options come in name => value pairs" if @args % 2;
    return ( \@date, $name, {@args} );
}

# What a tradition says about a date: ( text, extra fields ), or () if
# it says nothing.
sub _lookup {
    my ( $data, $name, $date, $opt ) = @_;
    _check_options( $data, $name, $opt );
    my $position = Date::DayOfWeek::Cycle::cycle_position( $data->{cycle} || 'weekday', @$date );

    # A date condition (Tuesday the 13th, the last Friday) beats the row
    for my $c ( @{ $data->{conditions} || [] } ) {
        next unless _condition_matches( $c, $position, @$date );
        my %row = %$c;
        delete @row{qw( weekday day month nth )};
        return _present( _choices( \%row, $data, $opt ) );
    }
    return _present( _position_choices( $data, $position, $opt ) );
}

sub _condition_matches {
    my ( $c, $weekday, $day, $month, $year ) = @_;
    return 0 unless $c->{weekday} eq $weekday;
    return 0 if defined $c->{day}   && $c->{day} != $day;
    return 0 if defined $c->{month} && $c->{month} != $month;
    if ( defined $c->{nth} ) {
        my $nth = $c->{nth} > 0
            ? int( ( $day - 1 ) / 7 ) + 1
            : -( int( ( Date::DayOfWeek::days_in_month( $month, $year ) - $day ) / 7 ) + 1 );
        return 0 unless $nth == $c->{nth};
    }
    return 1;
}

# The choices for one position: its row, or both halves of a split
# position (just one, when the hour is given).
sub _position_choices {
    my ( $data, $position, $opt ) = @_;
    my $rows = defined $opt->{variant} ? $data->{variants}{ $opt->{variant} }{rows} : $data->{rows};
    my $split = ( $data->{splits} || {} )->{$position};
    return _choices( $rows->{$position}, $data, $opt ) unless $split;

    my @halves = defined $opt->{hour}
        ? ( $opt->{hour} < $split->{hour} ? $split->{before} : $split->{after} )
        : ( $split->{before}, $split->{after} );
    my @choices;
    for my $half (@halves) {
        push @choices, map { [ [ $half, @{ $_->[0] } ], $_->[1], $_->[2] ] } _choices( $rows->{$half}, $data, $opt );
    }
    return @choices;
}

# Every way a row can be read with the options given, as
# [ [ labels ], plain row, { shared extra fields } ]. A row keyed by an
# option's values gives one choice per value (or just the one asked for).
sub _choices {
    my ( $row, $data, $opt ) = @_;
    return () unless defined $row;
    my $options = $data->{options} || {};
    my %by_value;
    for my $o ( keys %$options ) { $by_value{$_} = $o for @{ $options->{$o} } }
    return ( [ [], $row, {} ] ) unless ref $row eq 'HASH' && !exists $row->{text};

    my ($value) = grep { $by_value{$_} } sort keys %$row;
    my $option = $by_value{$value};
    my %extra  = map { $_ => $row->{$_} } grep { !$by_value{$_} } keys %$row;
    my @values = grep { exists $row->{$_} } @{ $options->{$option} };
    @values = grep { $_ eq $opt->{$option} } @values if defined $opt->{$option};

    my @choices;
    for my $v (@values) {
        push @choices, map { [ [ $v, @{ $_->[0] } ], $_->[1], { %extra, %{ $_->[2] } } ] }
            _choices( $row->{$v}, $data, $opt );
    }
    return @choices;
}

# Choices as lore() returns them: ( text, extra fields ). One choice
# gives its text and fields. Several give their texts joined with ' / ',
# then each choice by label, then the extra fields they all share.
sub _present {
    my @choices = @_;
    return () unless @choices;
    if ( @choices == 1 ) {
        my ( $labels, $row, $extra ) = @{ $choices[0] };
        return ( _flatten($row), map { $_ => $extra->{$_} } sort keys %$extra );
    }
    my @texts = map { ( _flatten( $_->[1] ) )[0] } @choices;
    my %shared = %{ $choices[0][2] };
    for my $c ( @choices[ 1 .. $#choices ] ) {
        for my $k ( keys %shared ) {
            delete $shared{$k} unless exists $c->[2]{$k} && $c->[2]{$k} eq $shared{$k};
        }
    }
    return ( join( ' / ', @texts ), ( map { join( '_', @{ $choices[$_][0] } ) => $texts[$_] } 0 .. $#choices ),
        map { $_ => $shared{$_} } sort keys %shared );
}

sub _check_options {
    my ( $data, $name, $opt ) = @_;
    for my $key ( sort keys %$opt ) {
        my $value = $opt->{$key};
        if ( $key eq 'variant' && $data->{variants} && %{ $data->{variants} } ) {
            croak "Tradition '$name' has no variant " . Date::DayOfWeek::_show($value) . '. It has: '
                . join( ', ', sort keys %{ $data->{variants} } )
                unless defined $value && $data->{variants}{$value};
        }
        elsif ( $key eq 'hour' && $data->{splits} && %{ $data->{splits} } ) {
            croak "Hour must be a number from 0 up to 24, not " . Date::DayOfWeek::_show($value)
                unless defined $value && !ref $value && $value =~ /^\d+(?:\.\d+)?$/ && $value < 24;
        }
        elsif ( my $values = ( $data->{options} || {} )->{$key} ) {
            croak "Option '$key' of '$name' must be one of " . join( ', ', @$values ) . ', not '
                . Date::DayOfWeek::_show($value)
                unless defined $value && grep { $_ eq $value } @$values;
        }
        else {
            my @has = _option_names($data);
            croak "Tradition '$name' has no option '$key'. It has: " . ( @has ? join( ', ', @has ) : 'none' );
        }
    }
    return;
}

# The options lore() accepts for a tradition.
sub _option_names {
    my $data = shift;
    my @names = keys %{ $data->{options} || {} };
    push @names, 'hour'    if $data->{splits}   && %{ $data->{splits} };
    push @names, 'variant' if $data->{variants} && %{ $data->{variants} };
    return sort @names;
}

# A row as ( text, extra fields ). A list of lines is joined with spaces
# and also given as 'lines'.
sub _flatten {
    my $row = shift;
    if ( ref $row eq 'ARRAY' ) {
        return ( join( ' ', @$row ), lines => [@$row] );
    }
    if ( ref $row eq 'HASH' ) {
        my %extra = %$row;
        my ( $text, @more ) = _flatten( delete $extra{text} );
        return ( $text, @more, map { $_ => $extra{$_} } sort keys %extra );
    }
    return ($row);
}

sub traditions {
    croak "traditions() takes field => value pairs, such as cycle => 'weekday'" if @_ % 2;
    my %want = @_;
    for my $field ( sort keys %want ) {
        croak "traditions() cannot filter on '$field'. It can filter on: " . join( ', ', sort keys %FILTER )
            unless $FILTER{$field};
    }
    return lore_names() unless %want;

    my @names;
NAME: for my $name ( lore_names() ) {
        my $info = _info( _tradition( $name, 'traditions' ) );
        for my $field ( keys %want ) {
            my ( $have, $want ) = ( $info->{$field}, $want{$field} );
            next NAME unless defined $have;
            next NAME unless ref $want eq 'Regexp' ? $have =~ $want : $have eq $want;
        }
        push @names, $name;
    }
    return @names;
}

sub tradition_info {
    return Storable::dclone( _info( _tradition( shift, 'tradition_info' ) ) );
}

# Everything about a tradition except its rows, with the defaults filled in.
sub _info {
    my $data = shift;
    my %info = %$data;
    delete $info{rows};
    $info{cycle}    = 'weekday' unless defined $info{cycle};
    $info{verified} = $info{verified} ? 1 : 0;
    $info{options}  = $data->{options} || {};
    $info{variants} = [ sort keys %{ $data->{variants} || {} } ];
    $info{splits}   = $data->{splits} || {};
    $info{conditions} = $data->{conditions} || [];
    return \%info;
}

sub lore_values {
    my $name = shift;
    my $data = _tradition( $name, 'lore_values' );
    croak "lore_values() options come in name => value pairs" if @_ % 2;
    my %opt = @_;
    _check_options( $data, $name, \%opt );
    my $cycle = Date::DayOfWeek::Cycle::cycle_info( $data->{cycle} || 'weekday' );
    my $rows  = defined $opt{variant} ? $data->{variants}{ $opt{variant} }{rows} : $data->{rows};
    my $splits = $data->{splits} || {};
    my @values;
    for my $position ( map { $splits->{$_} ? @{ $splits->{$_} }{qw( before after )} : $_ } @{ $cycle->{names} } ) {
        my ($text) = _present( _choices( $rows->{$position}, $data, \%opt ) );
        push @values, $position => $text if defined $text;
    }
    return @values;
}

sub cycles {
    return Date::DayOfWeek::Cycle::cycle_names();
}

sub validate_lore {
    my ( $data, $where, $expect ) = @_;
    $where = 'tradition' unless defined $where;
    my $fail = sub { croak "Lore file $where: $_[0]" };

    $fail->('must be a JSON object') unless ref $data eq 'HASH';
    for my $key ( sort keys %REQUIRED ) {
        $fail->("missing '$key'") unless exists $data->{$key};
    }
    for my $key ( sort keys %$data ) {
        $fail->("unknown key '$key'") unless $REQUIRED{$key} || $OPTIONAL{$key};
    }

    my $name = $data->{name};
    $fail->("'name' must be lower-case letters, digits and underscores")
        unless defined $name && !ref $name && $name =~ /^[a-z0-9_]+$/;
    $fail->("'name' is '$name' but the file is named '$expect'")
        if defined $expect && $name ne $expect;

    for my $key (qw( title summary about region era full_text notes )) {
        next unless exists $data->{$key};
        $fail->("'$key' must be text") if !defined $data->{$key} || ref $data->{$key}
            || $data->{$key} !~ /\S/;
    }

    my $cycle = exists $data->{cycle} ? $data->{cycle} : 'weekday';
    $fail->("'cycle' must be text") if !defined $cycle || ref $cycle;
    my $positions = _positions($cycle) or $fail->("unknown cycle '$cycle'");

    for my $key (qw( variants options splits )) {
        $fail->("'$key' must be an object")
            if exists $data->{$key} && ref $data->{$key} ne 'HASH';
    }
    $fail->("'conditions' must be a list")
        if exists $data->{conditions} && ref $data->{conditions} ne 'ARRAY';

    my $by_value = _check_option_lists( $data->{options} || {}, $fail );
    my %valid    = _row_keys( $data->{splits} || {}, $positions, $cycle, $fail );
    my $conditions = $data->{conditions} || [];

    my $rows = $data->{rows};
    $fail->("'rows' must be an object") unless ref $rows eq 'HASH';
    $fail->("'rows' is empty") unless %$rows || @$conditions;
    _check_rows( $rows, \%valid, $by_value, $positions, $cycle, '', $fail );

    if (@$conditions) {
        $fail->("conditions only work on the weekday cycle, not '$cycle'") unless $cycle eq 'weekday';
        _check_condition( $conditions->[$_], $_ + 1, $by_value, $fail ) for 0 .. $#$conditions;
    }

    my $variants = $data->{variants} || {};
    for my $v ( sort keys %$variants ) {
        $fail->("variant names are lower-case letters, digits and underscores, not '$v'")
            unless $v =~ /^[a-z0-9_]+$/;
        my $var = $variants->{$v};
        $fail->("variant '$v' must be an object") unless ref $var eq 'HASH';
        $fail->("variant '$v' needs 'rows'") unless exists $var->{rows};
        for my $key ( sort keys %$var ) {
            $fail->("variant '$v': unknown key '$key'") unless $VARIANT_KEY{$key};
        }
        $fail->("variant '$v': 'rows' must be an object") unless ref $var->{rows} eq 'HASH';
        $fail->("variant '$v': 'full_text' must be text")
            if exists $var->{full_text} && ( !defined $var->{full_text} || ref $var->{full_text} || $var->{full_text} !~ /\S/ );
        $fail->("variant '$v': 'rows' is empty") unless %{ $var->{rows} };
        _check_rows( $var->{rows}, \%valid, $by_value, $positions, $cycle, "variant '$v': ", $fail );
        _check_sources( $var->{sources}, "variant '$v': ", $fail ) if exists $var->{sources};
    }

    _check_sources( $data->{sources}, '', $fail );
    _check_examples( $data->{examples}, $fail ) if exists $data->{examples};

    if ( exists $data->{verified} ) {
        my $v = $data->{verified};
        $fail->("'verified' must be true or false")
            unless JSON::PP::is_bool($v) || ( defined $v && !ref $v && $v =~ /^[01]$/ );
    }

    return 1;
}

# The documentation standard (issue #64). validate_lore() accepts a file
# with or without these; every tradition that ships must meet them: a
# summary, an about, examples that lore() really gives, and sources that
# say their grade, whether they were opened, and what they support.
sub validate_lore_docs {
    my ( $data, $where, $expect ) = @_;
    $where = 'tradition' unless defined $where;
    validate_lore( $data, $where, $expect );
    my $fail = sub { croak "Lore file $where: $_[0]" };

    for my $key (qw( summary about examples )) {
        $fail->("missing '$key'") unless exists $data->{$key};
    }
    $fail->("'examples' must have at least one example") unless @{ $data->{examples} };

    my $docs = sub {
        my ( $sources, $prefix ) = @_;
        for my $i ( 0 .. $#$sources ) {
            my ( $s, $n ) = ( $sources->[$i], $i + 1 );
            $fail->("${prefix}source $n needs a 'grade'") unless exists $s->{grade};
            $fail->("${prefix}source $n needs 'opened' (true or false)") unless exists $s->{opened};
            $fail->("${prefix}source $n needs a 'note' saying what it supports") unless exists $s->{note};
        }
    };
    $docs->( $data->{sources}, '' );
    my $variants = $data->{variants} || {};
    for my $v ( sort keys %$variants ) {
        $docs->( $variants->{$v}{sources}, "variant '$v': " ) if $variants->{$v}{sources};
    }

    # Run every example through the same code lore() uses.
    my $name = $data->{name};
    my ( %variant_seen, %value_seen );
    for my $i ( 0 .. $#{ $data->{examples} } ) {
        my ( $e, $n ) = ( $data->{examples}[$i], $i + 1 );
        my ( $y, $m, $d ) = split /-/, $e->{date};
        my %opt = %{ $e->{options} || {} };
        $opt{variant} = $e->{variant} if defined $e->{variant};
        my ($text) = eval { _lookup( $data, $name, [ $d + 0, $m + 0, $y + 0 ], \%opt ) };
        if ( my $err = $@ ) {
            $err =~ s/ at \S+ line \d+\.?\n?\z//;
            $fail->("example $n: $err");
        }
        $fail->("example $n: the tradition says nothing for $e->{date}") unless defined $text;
        $fail->( "example $n: lore() gives \"$text\", not \"$e->{text}\"" ) unless $text eq $e->{text};
        $variant_seen{ $e->{variant} } = 1 if defined $e->{variant};
        $value_seen{ $_ . "\0" . $opt{$_} } = 1 for keys %{ $e->{options} || {} };
    }
    for my $v ( sort keys %$variants ) {
        $fail->("variant '$v' needs an example") unless $variant_seen{$v};
    }
    my $options = $data->{options} || {};
    for my $o ( sort keys %$options ) {
        for my $value ( @{ $options->{$o} } ) {
            $fail->("option value '$value' of '$o' needs an example") unless $value_seen{"$o\0$value"};
        }
    }
    return 1;
}

# Checks 'options' and returns a map from each value to its option.
sub _check_option_lists {
    my ( $options, $fail ) = @_;
    my %by_value;
    for my $name ( sort keys %$options ) {
        $fail->("option names are lower-case letters, digits and underscores, not '$name'")
            unless $name =~ /^[a-z0-9_]+$/;
        $fail->("'hour' is not an option name: use 'splits'")       if $name eq 'hour';
        $fail->("'variant' is not an option name: use 'variants'") if $name eq 'variant';
        my $values = $options->{$name};
        $fail->("option '$name' must be a list of values") unless ref $values eq 'ARRAY' && @$values;
        my %seen;
        for my $value (@$values) {
            $fail->("option '$name': every value must be text")
                if !defined $value || ref $value || $value !~ /\S/;
            $fail->("option '$name' has '$value' twice") if $seen{$value}++;
            $fail->("value '$value' is in options '$by_value{$value}' and '$name'") if $by_value{$value};
            $by_value{$value} = $name;
        }
    }
    return \%by_value;
}

# Checks 'splits' and returns the keys a row may have: the cycle's
# positions, with each split position replaced by its two halves.
sub _row_keys {
    my ( $splits, $positions, $cycle, $fail ) = @_;
    my %valid = map { $_ => 1 } @$positions;
    my %split;
    for my $pos ( sort keys %$splits ) {
        $fail->("split '$pos' is not a position in the $cycle cycle") unless $valid{$pos};
        my $s = $splits->{$pos};
        $fail->("split '$pos' needs 'hour', 'before' and 'after'")
            unless ref $s eq 'HASH' && 3 == grep { defined $s->{$_} } qw( hour before after );
        for my $key ( sort keys %$s ) {
            $fail->("split '$pos': unknown key '$key'") unless $key =~ /^(?:hour|before|after)$/;
        }
        $fail->("split '$pos': 'hour' must be a number from 0 up to 24")
            unless !ref $s->{hour} && $s->{hour} =~ /^\d+(?:\.\d+)?$/ && $s->{hour} < 24;
        for my $half (qw( before after )) {
            my $n = $s->{$half};
            $fail->("split '$pos': '$half' must be lower-case letters, digits and underscores")
                unless !ref $n && $n =~ /^[a-z0-9_]+$/;
            $fail->("split '$pos': '$n' is already a position") if $valid{$n};
        }
        $fail->("split '$pos': 'before' and 'after' must differ") if $s->{before} eq $s->{after};
        $split{$pos} = $s;
    }
    for my $pos ( keys %split ) {
        $valid{$pos} = "split: use '$split{$pos}{before}' and '$split{$pos}{after}'";
        $valid{ $split{$pos}{$_} } = 1 for qw( before after );
    }
    return %valid;
}

sub _check_rows {
    my ( $rows, $valid, $by_value, $positions, $cycle, $prefix, $fail ) = @_;
    for my $key ( sort keys %$rows ) {
        my $ok = $valid->{$key};
        $fail->( "${prefix}row '$key' is not a position in the $cycle cycle ("
                . join( ', ', @$positions ) . ')' ) unless $ok;
        $fail->("${prefix}row '$key' is $ok") if $ok ne '1';
        _check_row( $rows->{$key}, "${prefix}row '$key'", $fail, $by_value );
    }
    return;
}

sub _check_sources {
    my ( $sources, $prefix, $fail ) = @_;
    $fail->("${prefix}'sources' must be a list") unless ref $sources eq 'ARRAY';
    $fail->("${prefix}'sources' must have at least one source") unless @$sources;
    for my $i ( 0 .. $#$sources ) {
        my $s = $sources->[$i];
        my $n = $i + 1;
        $fail->("${prefix}source $n must be an object") unless ref $s eq 'HASH';
        $fail->("${prefix}source $n needs a 'url' or a 'citation'")
            unless grep { defined $s->{$_} && !ref $s->{$_} && $s->{$_} =~ /\S/ } qw( url citation );
        $fail->("${prefix}source $n: 'url' must start with http:// or https://")
            if defined $s->{url} && $s->{url} !~ m{^https?://\S+$};
        $fail->("${prefix}source $n: 'grade' must be A, B or C")
            if exists $s->{grade} && !( defined $s->{grade} && $GRADE{ $s->{grade} } );
        $fail->("${prefix}source $n: 'opened' must be true or false")
            if exists $s->{opened}
            && !( JSON::PP::is_bool( $s->{opened} ) || ( defined $s->{opened} && !ref $s->{opened} && $s->{opened} =~ /^[01]$/ ) );
        $fail->("${prefix}source $n: 'note' must be text")
            if exists $s->{note} && ( !defined $s->{note} || ref $s->{note} || $s->{note} !~ /\S/ );
    }
    return;
}

# The examples are a list of { date, text, options, variant }. The shape
# is checked here; validate_lore_docs() also runs them.
sub _check_examples {
    my ( $examples, $fail ) = @_;
    $fail->("'examples' must be a list") unless ref $examples eq 'ARRAY';
    for my $i ( 0 .. $#$examples ) {
        my $e = $examples->[$i];
        my $n = $i + 1;
        $fail->("example $n must be an object") unless ref $e eq 'HASH';
        for my $key ( sort keys %$e ) {
            $fail->("example $n: unknown key '$key'") unless $EXAMPLE_KEY{$key};
        }
        $fail->("example $n needs a 'date'") unless exists $e->{date};
        my $date = $e->{date};
        $fail->("example $n: 'date' must look like YYYY-MM-DD")
            unless defined $date && !ref $date && $date =~ /^\d{4}-\d\d-\d\d$/;
        my ( $y, $m, $d ) = split /-/, $date;
        $fail->("example $n: '$date' is not a real date")
            unless Date::DayOfWeek::valid_date( $d + 0, $m + 0, $y + 0 );
        $fail->("example $n needs a 'text'") unless exists $e->{text};
        $fail->("example $n: 'text' must be text")
            if !defined $e->{text} || ref $e->{text} || $e->{text} !~ /\S/;
        $fail->("example $n: 'options' must be an object")
            if exists $e->{options} && ref $e->{options} ne 'HASH';
        $fail->("example $n: 'variant' must be text")
            if exists $e->{variant} && ( !defined $e->{variant} || ref $e->{variant} || $e->{variant} !~ /\S/ );
    }
    return;
}

sub _check_condition {
    my ( $c, $n, $by_value, $fail ) = @_;
    my $what = "condition $n";
    $fail->("$what must be an object") unless ref $c eq 'HASH';
    $fail->("$what needs 'weekday'") unless defined $c->{weekday};
    $fail->("$what: '$c->{weekday}' is not a weekday")
        unless !ref $c->{weekday} && grep { $_ eq $c->{weekday} } @{ _positions('weekday') };
    $fail->("$what needs 'text'") unless exists $c->{text};
    _check_row( $c->{text}, "$what 'text'", $fail );
    $fail->("$what needs 'day', 'month' or 'nth'") unless grep { exists $c->{$_} } qw( day month nth );
    $fail->("$what: 'day' must be a whole number from 1 to 31")
        if exists $c->{day} && !( defined $c->{day} && $c->{day} =~ /^\d+$/ && $c->{day} >= 1 && $c->{day} <= 31 );
    $fail->("$what: 'month' must be a whole number from 1 to 12")
        if exists $c->{month}
        && !( defined $c->{month} && $c->{month} =~ /^\d+$/ && $c->{month} >= 1 && $c->{month} <= 12 );
    $fail->("$what: 'nth' must be 1 to 5, or -1 to -5 counting from the end")
        if exists $c->{nth} && !( defined $c->{nth} && $c->{nth} =~ /^-?[1-5]$/ );
    $fail->("$what: 'day' and 'nth' cannot both be given") if exists $c->{day} && exists $c->{nth};
    return;
}

# A row is a line of text, a list of lines, or an object. An object has
# 'text', or is keyed by the values of one option (each value a row in
# turn); any other keys are extra fields.
sub _check_row {
    my ( $row, $what, $fail, $by_value ) = @_;
    $by_value ||= {};
    if ( ref $row eq 'ARRAY' ) {
        $fail->("$what is an empty list") unless @$row;
        for (@$row) {
            $fail->("$what: every line must be text") if !defined || ref || !/\S/;
        }
    }
    elsif ( ref $row eq 'HASH' ) {
        if ( exists $row->{text} ) {
            _check_row( $row->{text}, "$what 'text'", $fail );
            return;
        }
        my @values = sort grep { $by_value->{$_} } keys %$row;
        $fail->("$what needs 'text' or values of an option") unless @values;
        my %options = map { $by_value->{$_} => 1 } @values;
        $fail->( "$what mixes values of options " . join( ' and ', map {"'$_'"} sort keys %options ) )
            if keys %options > 1;
        _check_row( $row->{$_}, "$what '$_'", $fail, $by_value ) for @values;
    }
    elsif ( !defined $row || ref $row || $row !~ /\S/ ) {
        $fail->("$what must be text, a list of lines, or an object with 'text'");
    }
    return;
}

# The position names of a cycle (Date::DayOfWeek::Cycle), or undef if
# there is no such cycle.
sub _positions {
    my $cycle = shift;
    return undef unless defined $cycle && $cycle =~ /^[a-z0-9_]+$/;
    my $info = eval { Date::DayOfWeek::Cycle::cycle_info($cycle) } or return undef;
    return $info->{names};
}

1;

__END__

=head1 NAME

Date::DayOfWeek::Lore - read the weekday traditions from their data files

=head1 SYNOPSIS

    use Date::DayOfWeek::Lore qw( lore traditions tradition_info lore_values cycles );

    print lore( 23, 12, 2026, 'wedding' );   # "Wednesday the best day of all"
    print lore( $datetime, 'wedding' );      # any date object
    print lore('wedding');                   # today
    my ( $text, %extra ) = lore_row( 23, 12, 2026, 'wedding' );    # and the row's other fields
    my $all = lore( 23, 12, 2026 );          # { tradition => text, ... } for that day

    my @names = traditions();                # every tradition, sorted
    my @ghana = traditions( region => qr/Ghana/ );
    my $info  = tradition_info('wedding');   # title, region, sources, ...
    my %rows  = lore_values('wedding');      # monday => "Monday for wealth", ...
    my @cycle = cycles();                    # 'weekday', and any other cycles

    use Date::DayOfWeek::Lore qw( lore_names lore_data validate_lore );
    my $data = lore_data('wedding');         # the raw data, checked
    validate_lore( $my_data, 'my.json' );    # croaks if something is wrong

=head1 DESCRIPTION

Every weekday tradition (a rhyme, a set of day names, a list of omens) is a
JSON data file, not a module. This module finds those files, checks them,
and reads them for a date with L</lore>. L<Date::DayOfWeek> exports the
same functions, so C<use Date::DayOfWeek qw(lore)> works too.

The files live in C<Date/DayOfWeek/Lore/> under any directory on C<@INC>
(see L<Date::DayOfWeek::DataFile>). How to write one is in
L<Date::DayOfWeek::Lore::Authoring>.

=head2 The file format

    {
      "name":    "wedding",
      "title":   "Wedding days",
      "summary": "Which weekday to marry on.",
      "about":   "A few short paragraphs: what it is, where it is recorded ...",
      "region":  "England, Ireland, United States",
      "era":     "in print by 1906",
      "cycle":   "weekday",
      "rows": {
        "monday":    "Monday for wealth",
        "wednesday": "Wednesday the best day of all"
      },
      "full_text": "Monday for wealth,\nTuesday for health, ...",
      "sources":   [ { "url": "https://...", "grade": "B", "opened": true, "note": "..." } ],
      "verified":  true,
      "examples":  [ { "date": "2026-12-23", "text": "Wednesday the best day of all" } ]
    }

=over 4

=item name, title, rows, sources

Required. C<name> is the file name without C<.json>: lower-case letters,
digits and underscores.

=item rows

One entry per position in the cycle. For the weekday cycle the keys are
C<sunday> to C<saturday>. A row is a line of text, a list of lines (for a
day with two lines, such as the Sabbath child), or an object with a C<text>
entry and any other fields (for example C<meaning>). A missing day means the
tradition says nothing about that day.

=item sources

At least one. Each has a C<url> (http or https) or a C<citation> (a book or
article), and may have a C<grade> (C<A>, C<B> or C<C>), C<opened> (true if
the page or book was read, false if it was only seen in a search result or
quoted by someone else) and a C<note> (what it supports, and why it is weak
if it is). A tradition that ships must give all three; see
L</validate_lore_docs>.

=item summary, about, region, era, full_text, notes

Optional text. C<summary> is one sentence. C<about> is a few short
paragraphs, separated by a blank line.

=item examples

Optional here, required for a tradition that ships. A list of
C<< { "date": "YYYY-MM-DD", "text": "..." } >>, with C<options> (an object)
and C<variant> where the example uses them. C<text> is what C<lore()> gives
for that date; L</validate_lore_docs> runs every example to check it.

=item cycle

Optional. C<weekday> is the default. Any cycle known to
L<Date::DayOfWeek::Cycle> may be named, and then the row keys are that
cycle's position names.

=item verified

Optional, true or false. False means the wording is not confirmed yet.

=item options

Choices a reader makes, such as male or female names, each with its list
of values:

    "options": { "sex": [ "m", "f" ] }

A row keyed by an option's values (C<{ "m": "Kofi", "f": "Afua" }>) has
no C<text>; each value holds a row of its own, which may be keyed by
another option in turn. Other keys in such a row are extra fields shared
by every value. A value may belong to only one option. C<hour> and
C<variant> are not option names.

=item splits

A position divided at an hour (0 up to 24), with names for its two
halves. The rows use the halves, not the position:

    "splits": { "wednesday": { "hour": 18, "before": "wednesday_day", "after": "wednesday_night" } }

=item conditions

A list of date rules, each with a C<weekday>, a C<text> (a row), and at
least one of C<day> (1 to 31), C<month> (1 to 12) and C<nth> (1 to 5 for
the first to fifth such weekday of the month, -1 to -5 counting from the
end; not with C<day>). Other keys are extra fields. The first condition
that matches a date is the answer for that date, ahead of the row. With
conditions, C<rows> may be empty. The weekday cycle only.

=item variants

Other wordings, by name. Each has its own C<rows> (required, and complete:
they do not fall back to the main rows) and may have C<title>,
C<summary>, C<full_text>, C<sources>, C<notes> and C<verified>.

=back

=head2 Options in lore()

    lore( $d, $m, $y, 'akan', sex => 'f' );          # "Afua"
    lore( $d, $m, $y, 'akan' );                      # "Kofi / Afua"
    lore( $d, $m, $y, 'mahabote', hour => 20 );      # Wednesday after 18:00
    lore( $d, $m, $y, 'wedding', variant => 'baltimore' );

When an option is left out, every choice comes back: in scalar context
their texts joined with C<' / '>. L</lore_row> also gives each choice
by its value (or split half), then the extra fields they share. A value
not in the option's list, an option the tradition does not have, an
unknown variant, or an hour outside 0 up to 24 croaks.

Any other key is an error, so a misspelled key is caught.

=head2 Traditions in this distribution

Each has its own page: the text, the days, the sources with their grades,
and examples.

=over 4

=item baby

A newborn should be taken first into the sunlight on a Sunday, and Thursday has one lucky hour just before sunrise for birth. L<Date::DayOfWeek::Lore::Baby>.

=item birthday

"Monday's child is fair of face": a child's nature from the weekday of
their birth. L<Date::DayOfWeek::Lore::Birthday>. Also
L<Date::DayOfWeek::Birthday>.

=item company

Company on Sunday means company all the week, and company on Monday means company every day of the week. L<Date::DayOfWeek::Lore::Company>.

=item nails

What cutting your nails on each weekday brings.
L<Date::DayOfWeek::Lore::Nails>. Also L<Date::DayOfWeek::Nails>.

=item nine_sundays

Cutting the finger-nails nine Sundays in succession brings the sweetheart to dine. L<Date::DayOfWeek::Lore::NineSundays>.

=item old_shoes

Old shoes were buried on Monday morning to keep the devil down through the week. L<Date::DayOfWeek::Lore::OldShoes>.

=item rit_vendredi

A French proverb that laughter on Friday is followed by tears on Sunday. L<Date::DayOfWeek::Lore::RitVendredi>.

=item sneeze

What a sneeze on each weekday foretells. L<Date::DayOfWeek::Lore::Sneeze>.
Also L<Date::DayOfWeek::Sneeze>.



=item solomon_grundy

The nursery rhyme that lives a whole life in one week, from birth on Monday to burial on Sunday. L<Date::DayOfWeek::Lore::SolomonGrundy>.

=item sundays_sail

A Newfoundland couplet saying that a sail on Sunday will never fail. L<Date::DayOfWeek::Lore::SundaysSail>.



=item unlucky

Friday is an unlucky day for travel, new work, sailing, nail-cutting and moving house. L<Date::DayOfWeek::Lore::Unlucky>.













=back

The planned traditions are listed on the roadmap; see the README.

=head1 FUNCTIONS

=head2 lore

    my $text = lore( $day, $month, $year, $name, %options );
    my $text = lore( $date_object, $name, %options );
    my $text = lore( $name, %options );        # today
    my $all  = lore( $day, $month, $year );    # every tradition

What tradition C<$name> says about the date. The date is a day, month and
year, a date object (read the same way as L<Date::DayOfWeek/dayofweek>
reads one), or nothing for today.

The answer is the text, in every context, so C<print lore(...)> prints the
text and nothing else. A row of two or more lines comes back joined with
spaces. A day the tradition says nothing about gives C<undef>, or an empty
list in list context. For the row's other fields, such as C<meaning>, use
L</lore_row>.

With no name, the answer is a hash reference of every tradition that has
something to say about the date, name => text.

Options come after the name. Which ones a tradition takes is in
C<< tradition_info($name)->{options} >>.

=head2 lore_row

    my ( $text, %extra ) = lore_row( $day, $month, $year, $name, %options );
    my ( $text, %extra ) = lore_row( $date_object, $name, %options );
    my ( $text, %extra ) = lore_row( $name, %options );    # today

Like L</lore>, but gives the text and then the row's other fields as
name => value pairs: C<lines> for a row of several lines, and anything else
the row has (such as C<meaning>). A day with nothing gives an empty list.
The name of a tradition is required.

    my ( $text, %extra ) = lore_row( 19, 12, 2026, 'wedding' );

When an option is left out and the tradition has several choices, the list
is the joined text, then each choice by its value (or split half), then the
extra fields they share. This is the list C<lore()> gave in list context
before 2.002.

=head2 traditions

    my @names = traditions();
    my @names = traditions( cycle => 'weekday' );
    my @names = traditions( region => qr/Ghana/, verified => 1 );

The names of the traditions, sorted. With field => value pairs, only the
traditions where every field matches: a string matches exactly, a C<qr//>
matches as a regular expression. The fields are C<name>, C<title>,
C<summary>, C<region>, C<era>, C<cycle> (C<weekday> if the file does not
say), C<verified> (1 or 0), C<full_text> and C<notes>. A tradition without
the field does not match.

=head2 tradition_info

    my $info = tradition_info('wedding');
    print $info->{title}, ' (', $info->{region}, ")\n";

Everything about a tradition except its rows, as a hash reference: C<name>,
C<title>, C<cycle> and C<sources> always, C<verified> as 1 or 0, any of
C<summary>, C<region>, C<era>, C<full_text> and C<notes> the file has, and
C<options>, C<variants> (a list of names), C<splits> and C<conditions>,
which are empty when the tradition has none. It is a copy.

=head2 lore_values

    my @pairs = lore_values('wedding');
    my %rows  = lore_values('wedding');

Every row of the tradition, as position => text pairs in cycle order
(C<sunday> first, for the weekday cycle). Positions with no row are left
out. Takes the same options as L</lore>.

=head2 cycles

    my @cycles = cycles();

The names of every cycle, sorted: C<weekday> and any cycle files installed.
The same as L<Date::DayOfWeek::Cycle/cycle_names>.

=head2 lore_names

    my @names = lore_names();

The names of every tradition installed, sorted.

=head2 lore_data

    my $data = lore_data('wedding');

The tradition's data as a hash reference, checked by L</validate_lore>. Each
call returns a fresh copy, so changing it does not change what later calls
see. Files are read once and kept.

=head2 validate_lore

    validate_lore( $data );
    validate_lore( $data, $file_name );
    validate_lore( $data, $file_name, $expected_name );

Checks a tradition's data against the format above. Returns 1, or croaks
with the file name (if given) and the first problem found. With
C<$expected_name>, the C<name> inside must match it.

=head2 validate_lore_docs

    validate_lore_docs( $data, $file_name, $expected_name );

Everything C<validate_lore> checks, and the documentation standard for a
tradition that ships: a C<summary>, an C<about>, at least one example;
every source (and every variant's source) has a C<grade>, C<opened> and a
C<note>; every example gives, through the same code C<lore()> uses, the
text it says; every variant and every value of every option has an
example. Returns 1, or croaks with the file name and the first problem.
The distribution's tests run it on every shipped tradition. See
L<Date::DayOfWeek::Lore::Authoring/DOCUMENTATION>.

=head1 ERRORS

=over 4

=item lore_data() needs a tradition name

=item Tradition names are lower-case letters, digits and underscores, not '...'

=item No tradition named '...'. Did you mean '...'?

=item No tradition named '...'. Known: ...

No data file of that name was found on C<@INC>. If a known name is close
(a typo away), the message suggests it; otherwise it lists the names that
were found.

=item lore() takes a day, month and year, or a date object, or nothing for today, then a tradition name

=item Not a valid date (day, month, year): ...

=item Cannot get a date from ...

See L<Date::DayOfWeek/ERRORS>.

=item lore() options come in name => value pairs

=item lore_values() options come in name => value pairs

=item lore() options need a tradition name

=item lore_row() needs a tradition name

=item Tradition '...' has no option '...'. It has: ...

=item Option '...' of '...' must be one of ..., not '...'

=item Tradition '...' has no variant '...'. It has: ...

=item Hour must be a number from 0 up to 24, not '...'

=item tradition_info() needs a tradition name

=item lore_values() needs a tradition name

=item traditions() takes field => value pairs, such as cycle => 'weekday'

=item traditions() cannot filter on '...'. It can filter on: ...

=item Lore file ...: ...

The file (or data) breaks the format. The message names the problem, for
example C<missing 'sources'>, C<unknown key 'sourse'>, C<row 'funday' is not
a position in the weekday cycle>, or C<source 1 needs a 'url' or a
'citation'>.

=back

Errors from reading the file itself (missing, not JSON) are described in
L<Date::DayOfWeek::DataFile>.

=head1 SEE ALSO

L<Date::DayOfWeek>, L<Date::DayOfWeek::DataFile>,
L<Date::DayOfWeek::Lore::Authoring>

=head1 AUTHOR

Rich Bowen (rbowen@rcbowen.com)

=head1 LICENSE

Copyright 2001-2026 Rich Bowen.

Licensed under the Apache License, Version 2.0 (the "License"); you may
not use this file except in compliance with the License. You may obtain a
copy of the License in the F<LICENSE> file, or at
L<https://www.apache.org/licenses/LICENSE-2.0>.

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS, WITHOUT
WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the
License for the specific language governing permissions and limitations
under the License.

=cut
