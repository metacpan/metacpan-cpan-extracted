package Devel::Pinpoint;
use v5.38;
use warnings FATAL => 'all';    # all that is not expected gives no answer

our $VERSION = "v0.0.2";

use B::SourceMap;
use Config;
use Cwd ();
use File::Find ();
use PerlIO ();
use Symbol ();
use XSLoader;

use Devel::Pinpoint::Concatenation qw(arguments_of);
use Devel::Pinpoint::Dereference qw(note_of);
use Devel::Pinpoint::Function qw(undefined_operands not_numeric_operands);
use Devel::Pinpoint::Source qw(operands_of drawing_of text_of);
use Devel::Pinpoint::Value qw(is_about_value unfit_operands);

XSLoader::load(__PACKAGE__, $VERSION);

my $NOT_NUMERIC = qr/\AArgument (".*") isn't numeric/s;

my @paths;    # the files to point into
my %is_known;
my %operator_at;    # by the address of the op
my %function_at;
my %dereference_at;
my %chain_from;    # the dereferences in $x->{a}[0]{b}, by the address of the innermost op and their level

sub import ($class, @options) {
    die "Devel::Pinpoint has no options. A directory with modules is given to perl, as in -Ilib\n" if @options;
    my $is_first = !@paths;
    my @found    = grep { !$is_known{$_}++ } _modules();
    push @paths, $is_first ? $0 : (), @found;
    if (!$is_first) {
        _index_operators() if @found;
        return;
    }
    B::SourceMap->start(@paths);

    my ($previous_warn, $previous_die) = map { _handler_in($_) } @SIG{ qw(__WARN__ __DIE__) };
    # With goto, a handler from before sees who has called this one
    $SIG{__WARN__} = sub {
        no warnings;
        my $drawing = _drawing_for($_[0]);
        my $message = _with_drawing($_[0], $drawing);
        # As perl does with the name of a sub that does not exist
        return warn $message if !$previous_warn || !defined &$previous_warn;
        @_ = ($message);
        goto &$previous_warn;
    };
    $SIG{__DIE__} = sub {
        no warnings;
        my $drawing      = _drawing_for($_[0]);
        my $has_previous = $previous_die && defined &$previous_die;
        if (length $drawing) {
            # Here it sees this module, as the longer error has to be thrown after it
            my $error = _with_drawing($_[0], $drawing);
            &$previous_die("$error") if $has_previous;    # a copy, which it may change
            die $error;
        }
        goto &$previous_die if $has_previous;
    };
    return;
}

sub _handler_in ($handler) {
    return $handler if !$handler || ref $handler;
    return $handler =~ /\A(?:DEFAULT|IGNORE)\z/ ? undef : \&{ Symbol::qualify($handler, 'main') };
}

# In lib and t/lib, and in the directories of -I. Those of prove are in PERL5LIB, so all of @INC is searched.
sub _modules () {
    no warnings;    # the program has to start, whatever is in @INC, and when a directory cannot be read
    my %is_of_perl = map { $_ => 1 } @Config{ map { ("${_}libexp", "${_}archexp") } qw(site vendor) }, @Config{ qw(privlibexp archlibexp) };
    my $current    = _with_slash(Cwd::getcwd());
    # Not all that is below the current directory, which could be a whole home directory
    my @directories = grep { !_is_installed("$_/") && index($current, _with_slash(Cwd::abs_path($_))) != 0 }
        grep { -d } 'lib', 't/lib', grep { !ref && !$is_of_perl{$_} } @INC;

    my @found;
    File::Find::find({ no_chdir => 1, follow_fast => 1, follow_skip => 2, wanted => sub { push @found, $_ if /\.pm\z/ } }, @directories) if @directories;
    # Perl loads ./plugins/Shop.pm as plugins/Shop.pm
    return grep { !_is_installed($_) } map { s{\A\./+}{}r } @found;
}

# By cpanm or carton
sub _is_installed ($path) { return $path =~ m{(?:\A|/)lib/perl5/} }

sub _with_slash ($path) { return ($path // '') =~ s{/*\z}{/}r }

# Nothing may go wrong here: the program has to go on, and the message has to come out.
# This has to be called in a statement of its own. So has _interrupted, and before any match, as it reads $1.
sub _drawing_for ($message) {
    return '' if length ref $message;
    local ($@, $SIG{__DIE__});
    return eval {
        no warnings qw(numeric uninitialized);    # of an index in $x->[$i]{a}
        my $interrupted = _interrupted();
        local $!;    # it is 0 from here on, and could be one of the values
        local $.;    # the file that the program has read last, as the source is read here
        $interrupted && _pinpoint($message, $interrupted);
    } // '';
}

sub _pinpoint ($message, $interrupted) {
    return _pinpoint_dereference($message, $interrupted->{dereference}) if $interrupted->{dereference};
    my $is_undefined = $message =~ /\AUse of uninitialized value/;
    my ($not_numeric) = $message =~ $NOT_NUMERIC;
    return _pinpoint_value($message, $interrupted) if !$is_undefined && !defined $not_numeric;

    my $operator = _operator_at($interrupted->{address});
    # $text .= sprintf('%s', $x) can be a single op, where the .= was
    return _pinpoint_function($message, $interrupted, $not_numeric) if !$operator || $interrupted->{is_sprintf};
    # The op may be gone, and another one be there now
    return if index($message, " at $operator->{file} line ") < 0;

    my @marks = $is_undefined ? _undefined_in($operator, $interrupted) : _not_numeric_in($operator, $interrupted, $not_numeric);
    return @marks ? drawing_of($operator->{file}, @marks) : undef;
}

sub _pinpoint_function ($message, $interrupted, $not_numeric) {
    my $function = $function_at{ $interrupted->{address} } or return;
    # As for an operator. The optimizer makes a multiconcat of a sprintf.
    return if index($message, " at $function->{file} line ") < 0 || $interrupted->{op} !~ /\A(?:$function->{op}|multiconcat|substr_left)\z/;
    # What the program itself says with these can look the same
    return if $function->{op} =~ /\A(?:die|warn)\z/ && ($message !~ / in $function->{op} at / || $function->{operands}->@* < 2);
    my @operands = defined $not_numeric
        ? not_numeric_operands($function, $interrupted, $not_numeric, sub ($text) { _message_about($text) eq $not_numeric })
        : undefined_operands($function, $interrupted);
    return if !@operands;
    return drawing_of($function->{file}, @operands);
}

# A value that is defined, but cannot be used like this
sub _pinpoint_value ($message, $interrupted) {
    return if !is_about_value($message, $interrupted->{op});
    my $source = _operator_at($interrupted->{address}) // $function_at{ $interrupted->{address} };
    return if !$source || $source->{op} ne $interrupted->{op} || index($message, " at $source->{file} line ") < 0;
    my @marks = unfit_operands($message, $source, $interrupted) or return;
    return drawing_of($source->{file}, @marks);
}

sub _pinpoint_dereference ($message, $interrupted) {
    my $note = note_of($message, $interrupted) // return;
    _index_operators() if !_is_compiling();
    my $dereference = $dereference_at{ $interrupted->{address} };
    if (defined $interrupted->{step}) {
        # Its first op is the innermost one, or a dereference of something that is not simple
        my $innermost = $dereference ? $dereference->{innermost} : $interrupted->{address};
        my $level     = $dereference ? $dereference->{level} : 0;
        $dereference = $chain_from{$innermost}[ $level + $interrupted->{step} ];
    }
    return if !$dereference || index($message, " at $dereference->{file} line ") < 0;
    # Of Some::Class->new the message says it all
    my $text = text_of($dereference->{file}, $dereference->{operand});
    return if $text eq '__PACKAGE__' || qq{"$text"} eq $note;
    return drawing_of($dereference->{file}, { $dereference->{operand}->%*, note => $note });
}

sub _undefined_in ($operator, $interrupted) {
    my ($ranges, @undefined);
    if (my $values = $interrupted->{operands}) {
        return if $operator->{op} ne $interrupted->{op};
        # "$x$y" is a concat too
        $ranges    = $operator->{string} ? [ arguments_of($operator, [ (undef) x 3 ]) ] : [ operands_of($operator) ];
        @undefined = grep { !defined $values->[$_] } 0, 1;
        # Perl does not mind when $sum is not defined in $sum += 1
        shift @undefined if @undefined > 1 && $operator->{text} && $operator->{text} =~ /\A(?:[-+.]|[|^]\.?)=\z/;
    } elsif ($interrupted->{undefined} && $operator->{op} eq 'concat') {
        $ranges    = [ arguments_of($operator, $interrupted->{constants}) ];
        @undefined = $interrupted->{undefined}->@*;
    }
    return if !$ranges || !@$ranges;
    return map {
        {
            $ranges->[$_]->%*, note => 'undef'
        }
    } @undefined;
}

sub _not_numeric_in ($operator, $interrupted, $shown) {
    my $values = $interrupted->{operands};
    return if !$values || $operator->{op} ne $interrupted->{op};
    # An object may be a number in its own way. On the left of "x" is a text.
    my @wrong  = grep { defined $values->[$_] && !ref $values->[$_] && _message_about("$values->[$_]") eq $shown } $operator->{op} eq 'repeat' ? 1 : (0, 1);
    my @ranges = operands_of($operator) or return;
    return map {
        {
            $ranges[$_]->%*, note => $shown
        }
    } @wrong;
}

# How perl shows this text when it is used as a number, or nothing when it is one
sub _message_about ($text) {
    # A handler is not called inside of another one, so this has to be an error
    return '' if defined eval { 0 + $text };
    return $@ =~ $NOT_NUMERIC ? $1 : '';
}

sub _operator_at ($address) {
    _index_operators() if !_is_compiling();
    return $operator_at{$address};
}

# To know what has been compiled up to now, the recording has to stop. A file that is being compiled would be lost.
sub _is_compiling () {
    return 1 if ${^GLOBAL_PHASE} eq 'START';
    for (my $level = 0; my $name = (caller $level)[3]; $level++) {
        return 1 if $name =~ /::BEGIN\z/
    }
    return 0;
}

sub _index_operators () {
    my $operators = B::SourceMap->stop;
    B::SourceMap->start(@paths);
    for my $operator (@$operators) {
        push $operators->[ $operator->{parent} ]{inside}->@*, $operator if defined $operator->{parent};
        # From the outside to the inside: a multiconcat is where the outermost one was
        $operator_at{ $operator->{address} } = $operator;
        $operator_at{$_}                     = $operator for ($operator->{multiconcat} // [])->@*;
    }
    for my $function (B::SourceMap->functions->@*) {
        $function_at{$_} = $function for $function->{address}, ($function->{multiconcat} // [])->@*;
    }
    my %chains;
    for my $dereference (B::SourceMap->dereferences->@*) {
        $dereference_at{ $dereference->{address} }                    = $dereference;
        $chains{ $dereference->{innermost} }[ $dereference->{level} ] = $dereference if $dereference->{innermost};
    }
    # Nothing is left of a chain that had this address before
    @chain_from{ keys %chains } = values %chains;
    return;
}

# The source is in bytes, and the message may be in characters
sub _with_drawing ($message, $drawing) {
    return $message if !length $drawing;
    utf8::decode($drawing) if utf8::is_utf8($message) || grep { $_ eq 'utf8' } PerlIO::get_layers(*STDERR);
    return $message . $drawing;
}

1;

__END__

=encoding utf-8

=head1 NAME

Devel::Pinpoint - Point at the value that a warning or an error is about

=for highlighter language=text

=head1 SYNOPSIS

    % cat app.pl
    use warnings;

    my $user = { name => 'Kay' };
    print "Hello $user->{name}, your plan is $user->{plan}.\n";

    % perl -MDevel::Pinpoint app.pl
    Use of uninitialized value in concatenation (.) or string at app.pl line 4.
      4 | print "Hello $user->{name}, your plan is $user->{plan}.\n";
        |                                          ^^^^^^^^^^^^^ undef

=head1 DESCRIPTION

Perl tells you the line of a warning or an error, but often not which value in it is wrong. Devel::Pinpoint shows the line, and points at
the value.

The message of Perl stays as it is, so you can look it up in L<perldiag>.

=head1 MESSAGES

=head2 Undefined values

In operators, in strings, in functions such as C<join>, C<say> and C<sprintf>, and in front of C<=~>:

    Use of uninitialized value in addition (+) at app.pl line 10.
      10 | my $total = $order->{price} + $order->{shipping};
         |                               ^^^^^^^^^^^^^^^^^^ undef

    Use of uninitialized value in concatenation (.) or string at app.pl line 11.
      11 | my $hello = "Hello $user->{name} of $user->{city}";
         |                                     ^^^^^^^^^^^^^ undef

    Use of uninitialized value in join or string at app.pl line 12.
      12 | my $address = join ', ', $user->{name}, $user->{city};
         |                                         ^^^^^^^^^^^^^ undef

    Use of uninitialized value in pattern match (m//) at app.pl line 13.
      13 | my $is_near = $user->{city} =~ /^Kyoto/;
         |               ^^^^^^^^^^^^^ undef

=head2 Values that are not numbers

    Argument "3 pieces" isn't numeric in multiplication (*) at app.pl line 14.
      14 | my $sum = $order->{price} * $order->{count};
         |                             ^^^^^^^^^^^^^^^ "3 pieces"

    Argument "3 pieces" isn't numeric in sprintf at app.pl line 15.
      15 | my $number = sprintf '%05d', $order->{count};
         |                              ^^^^^^^^^^^^^^^ "3 pieces"

=head2 Method calls

    Can't call method "name" on an undefined value at app.pl line 16.
      16 | $order->{customer}->name;
         | ^^^^^^^^^^^^^^^^^^ undef

    Can't call method "first" on unblessed reference at app.pl line 17.
      17 | $order->{items}->first;
         | ^^^^^^^^^^^^^^^ ARRAY reference

    Can't call method "send" without a package or object reference at app.pl line 18.
      18 | $user->{email}->send;
         | ^^^^^^^^^^^^^^ ""

    Can't locate object method "year" via package "Shop::Date" at app.pl line 19.
      19 | $order->{date}->year;
         | ^^^^^^^^^^^^^^ Shop::Date object

=head2 Dereferences

In a chain such as C<< $order->{items}[0]{price} >>, the mark ends where the chain breaks:

    Can't use an undefined value as an ARRAY reference at app.pl line 20.
      20 | my @notes = @{ $order->{notes} };
         |                ^^^^^^^^^^^^^^^ undef

    Not a HASH reference at app.pl line 21.
      21 | my $first = $order->{items}{first};
         |             ^^^^^^^^^^^^^^^ ARRAY reference

    Can't use string ("Kay") as a HASH ref while "strict refs" in use at app.pl line 22.
      22 | my $family = $user->{name}{family};
         |              ^^^^^^^^^^^^^ "Kay"

    Can't use an undefined value as a subroutine reference at app.pl line 23.
      23 | $order->{on_change}->();
         | ^^^^^^^^^^^^^^^^^^^ undef

The same goes for C<Not an ARRAY reference>, C<Not a CODE reference> and C<Not a SCALAR reference>.

=head2 Numbers

    Illegal division by zero at app.pl line 24.
      24 | my $each = $order->{price} / $order->{people};
         |                              ^^^^^^^^^^^^^^^^ 0

    Illegal modulus zero at app.pl line 25.
      25 | my $rest = $order->{price} % $order->{people};
         |                              ^^^^^^^^^^^^^^^^ 0

    Can't take sqrt of -4 at app.pl line 26.
      26 | my $side = sqrt $order->{change};
         |                 ^^^^^^^^^^^^^^^^ -4

    Can't take log of 0 at app.pl line 27.
      27 | my $scale = log $order->{people};
         |                 ^^^^^^^^^^^^^^^^ 0

    Invalid negative number (-4) in chr at app.pl line 28.
      28 | my $letter = chr $order->{change};
         |                  ^^^^^^^^^^^^^^^^ -4

    Illegal hexadecimal digit '#' ignored at app.pl line 29.
      29 | my $color = hex $user->{color};
         |                 ^^^^^^^^^^^^^^ "#ff0000"

    Negative repeat count does nothing at app.pl line 30.
      30 | my $space = ' ' x ($width - length $user->{name});
         |                   ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ -1

The same goes for C<Illegal octal digit>, C<Illegal binary digit>, C<Integer overflow in hexadecimal number>,
C<< Hexadecimal number > 0xffffffff non-portable >>, C<Non-finite repeat count does nothing> and C<Cannot chr Inf>.

=head2 Texts and formats

    Wide character in say at app.pl line 31.
      31 | say $user->{title};
         |     ^^^^^^^^^^^^^^ has U+4F1A

    substr outside of string at app.pl line 32.
      32 | my $end = substr $user->{name}, $start;
         |                  ^^^^^^^^^^^^^ 3 characters
         |                                 ^^^^^^ 5

    Missing argument in sprintf at app.pl line 33.
      33 | my $row = sprintf '%s: %s', $user->{name};
         |                   ^^^^^^^^ needs 2 values, gets 1

    Redundant argument in sprintf at app.pl line 34.
      34 | my $cell = sprintf '%s', $user->{name}, $order->{price};
         |                                         ^^^^^^^^^^^^^^^ not used

The same goes for C<Wide character in print>, C<Wide character in hex> and C<Missing argument in printf>.

=head1 MODULES AND TESTS

    % perl -Ilib -MDevel::Pinpoint app.pl
    % PERL5OPT=-MDevel::Pinpoint prove -l

Devel::Pinpoint points into the program, and into the modules in F<lib>, in F<t/lib>, and in the directories of C<-I>. It leaves out
installed modules, and directories that C<use lib> adds later. It also leaves out C<-I.>, as this could be your whole home directory.

In a program, C<use Devel::Pinpoint;> does the same for all that comes after it.

=head1 LIMITATIONS

Run it with Perl 5.38 or later. Your program can still support older versions.

These messages have no mark:

=over 4

=item * about the key of a hash, as in C<< $count{ $user->{plan} } >>, and about a string with only a variable, as in C<"$plan">

=item * from functions such as C<sort>, C<split> and C<mkdir>

=item * from a dereference in a string, from a C<BEGIN> block, from a string C<eval>, and from a thread

=back

A program can notice the mark:

=over 4

=item * C<$@> contains it, so a test that compares all of C<$@> fails.

=item * A C<$SIG{__DIE__}> that was set before gets it, too, and has one more C<caller>.

=item * A C<$SIG{__WARN__}> or C<$SIG{__DIE__}> that the program sets later replaces the one of this module, and there are no marks.

=back

=head1 SEE ALSO

=over 4

=item * L<perldiag> explains the messages of Perl.

=item * L<B::SourceMap> tells where an operator is in the source. This module is built on it, as described in F<docs/design.md>.

=back

=head1 LICENSE

Copyright (C) kobaken.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=head1 AUTHOR

kobaken E<lt>kentafly88@gmail.comE<gt>

=cut
