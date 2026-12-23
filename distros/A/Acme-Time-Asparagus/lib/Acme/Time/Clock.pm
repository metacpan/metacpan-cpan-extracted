package Acme::Time::Clock;
use strict;
use warnings;

our $VERSION = '1.27';

use Carp ();
use File::Spec ();
use JSON::PP ();
use Acme::Time::FooClock ();

# The keys a clock file may have. The first four are required.
my @REQUIRED = qw( name title function hours );
my %ALLOWED  = map { $_ => 1 } @REQUIRED, qw( description url );

# Every Acme/Time/Clock/*.json on @INC, as name => path. The first file
# found for a name wins, just as with modules.
sub _files {
    my %found;
    for my $dir ( grep { !ref } @INC ) {
        my $path = File::Spec->catdir( $dir, 'Acme', 'Time', 'Clock' );
        next unless -d $path;
        opendir my $dh, $path or next;
        for my $file ( sort readdir $dh ) {
            next unless $file =~ /^([a-z0-9_]+)\.json$/;
            $found{$1} = File::Spec->catfile( $path, $file ) unless exists $found{$1};
        }
        closedir $dh;
    }
    return \%found;
}

sub list {
    return sort keys %{ _files() };
}

sub new {
    my ( $class, $name ) = @_;
    Carp::croak('new() needs a clock name')
        unless defined $name && !ref $name && length $name;
    my $files = _files();
    my $path  = $files->{ lc $name };
    Carp::croak( "No clock named '$name'. The clocks are: "
            . join( ', ', sort keys %$files ) )
        unless $path;
    return $class->from_file($path);
}

sub from_file {
    my ( $class, $path ) = @_;
    Carp::croak('from_file() needs a file name') unless defined $path;

    open my $fh, '<:raw', $path or Carp::croak("Cannot read clock file $path: $!");
    my $text = do { local $/; <$fh> };
    close $fh;

    my $data;
    if ( !eval { $data = JSON::PP->new->utf8->decode($text); 1 } ) {
        ( my $why = $@ ) =~ s/ at \S+ line \d+.*//s;
        Carp::croak("Clock file $path is not valid JSON: $why");
    }
    Carp::croak("Clock file $path must hold a JSON object, not a list or a value")
        unless ref $data eq 'HASH';

    ( my $file_name = ( File::Spec->splitpath($path) )[2] ) =~ s/\.json\z//i;
    my $problem = _problem( $data, $file_name );
    Carp::croak("Clock file $path: $problem") if $problem;

    return bless {%$data}, $class;
}

sub _is_text { return defined $_[0] && !ref $_[0] }

# What is wrong with a clock, or nothing.
sub _problem {
    my ( $data, $file_name ) = @_;

    for my $key (@REQUIRED) {
        return "'$key' is missing" unless exists $data->{$key};
    }
    for my $key ( sort keys %$data ) {
        return "unknown key '$key'" unless $ALLOWED{$key};
        next if $key eq 'hours';
        return "'$key' must be text" unless _is_text( $data->{$key} ) && $data->{$key} =~ /\S/;
    }

    return "name '$data->{name}' does not match the file name '$file_name'"
        unless $data->{name} eq $file_name;
    return "'function' must be a Perl name, not '$data->{function}'"
        unless $data->{function} =~ /\A[A-Za-z_]\w*\z/;

    my $hours = $data->{hours};
    return "'hours' must be a list of twelve names"
        unless ref $hours eq 'ARRAY';
    return "'hours' must be a list of twelve names, not " . scalar @$hours
        unless @$hours == 12;

    my %seen;
    for my $n ( 1 .. 12 ) {
        my $hour = $hours->[ $n - 1 ];
        return "hour $n must be text" unless _is_text($hour);
        return "hour $n is empty" unless $hour =~ /\S/;
        return "hour '$hour' has spaces at the ends or two in a row"
            if $hour =~ /\A\s|\s\z|\s\s/;
        # untime() reads 'X past Y' and 'X before Y', so a name with one
        # of those words in it could be read two ways.
        if ( $hour =~ /\b(past|before)\b/i ) {
            return "hour '$hour' has the word '" . lc($1) . "' in it";
        }
        return "'$hour' is on the clock twice" if $seen{ lc $hour }++;
    }
    return;
}

sub name        { return $_[0]{name} }
sub title       { return $_[0]{title} }
sub function    { return $_[0]{function} }
sub description { return $_[0]{description} }
sub url         { return $_[0]{url} }
sub hours       { return [ @{ $_[0]{hours} } ] }

sub time {
    my ( $self, $time ) = @_;
    return Acme::Time::FooClock::_phrase( $self->{hours}, $time );
}

sub untime {
    my ( $self, $phrase ) = @_;
    return Acme::Time::FooClock::_time_of( $self->{hours}, $phrase );
}

# use Acme::Time::Clock qw(sushi donut) gives the caller sushitime()
# and donuttime().
sub import {
    my ( $class, @names ) = @_;
    my $target = caller;
    my %taken;
    for my $name (@names) {
        my $clock    = $class->new($name);
        my $function = $clock->function;
        Carp::croak("Clocks '$taken{$function}' and '$name' both export $function")
            if $taken{$function};
        $taken{$function} = $name;
        no strict 'refs';
        *{"${target}::$function"} = sub { return $clock->time(shift) };
    }
    return;
}

# Documentation {{{

=head1 NAME

Acme::Time::Clock - Picture clocks from data files

=head1 SYNOPSIS

    use Acme::Time::Clock;

    my $clock = Acme::Time::Clock->new('sushi');
    print $clock->time('5:38'), "\n";                  # Tekka before Tamago
    print $clock->untime('Tekka before Tamago'), "\n"; # 5:40
    print join( ', ', Acme::Time::Clock->list ), "\n";
    # asparagus, aubergine, dimsum, donut, sushi

Or, to get the clock's own function:

    use Acme::Time::Clock 'sushi';
    print sushitime('12:00'), "\n";                    # California Roll

=head1 DESCRIPTION

Every clock in this distribution is a JSON file in
C<Acme/Time/Clock/>. This module reads them. To add a clock, write a
file. You do not need to write a module.

The sushi clock is the example. There is no Acme::Time::Sushi. There is
only F<Acme/Time/Clock/sushi.json>:

    {
      "name": "sushi",
      "title": "The Original Sushi Clock",
      "function": "sushitime",
      "description": "Noriko Kuwabara's handmade sushi clock ...",
      "url": "https://www.sushiclock.com/sushi.html",
      "hours": [
        "Ebi", "Ika", "Uni", "Maguro",
        "Kappa", "Tamago", "Hamachi", "Tekka",
        "Saba", "Ikura", "Unagi", "California Roll"
      ]
    }

Clock files are found on C<@INC>, like modules. Put yours in
F<Acme/Time/Clock/> under any directory on C<@INC> (for example with
C<use lib>, or C<perl -I>), and C<new>, C<list> and L<veggietime> will
find it. If two directories have a file with the same name, the one
found first on C<@INC> wins, so you can also replace a clock that comes
with the distribution.

The rules for reading the clock are the same as for
L<Acme::Time::Asparagus>: the time is rounded to the nearest five
minutes, midnight and noon are both the twelfth thing, and bad input
croaks.

=head1 THE CLOCK FILE

A clock file is a JSON object. It is read with L<JSON::PP>, as UTF-8.

=over 4

=item name

Required. The clock's name. It must be the same as the file name without
C<.json>, and it is made of lower-case letters, digits and underscores.
Files with other names are not clocks and are ignored.

=item title

Required. A short title, such as "The Donut Clock".

=item function

Required. The name of the function that C<use Acme::Time::Clock 'name'>
gives you, such as C<sushitime>.

=item hours

Required. Twelve names, from the thing at one o'clock to the thing at
twelve o'clock. No two may be the same (capital letters do not count),
none may be empty, and none may have the word "past" or "before" in it,
because then a phrase could be read two ways. "Pasta" is fine.

=item description

Optional. A sentence or two about the clock.

=item url

Optional. Where to see the clock, or buy one.

=back

Any other key is an error, so that a typo does not go unnoticed.

=head1 METHODS

=head2 new

    my $clock = Acme::Time::Clock->new('donut');

Finds the clock file with that name and reads it. Capital letters in the
name do not matter.

=head2 from_file

    my $clock = Acme::Time::Clock->from_file('my/clocks/birds.json');

Reads a clock from a file that need not be on C<@INC>. The file name,
without C<.json>, must match the C<name> in the file.

=head2 list

    my @names = Acme::Time::Clock->list;

The names of all the clocks that C<new> can find, sorted.

=head2 time

    print $clock->time('7:45');
    print $clock->time;          # the time now

Takes a time in the form hh:mm (hour 0 to 24) and returns the phrase for
it. With no argument it uses the current local time.

=head2 untime

    print $clock->untime('Saba before Tekka');   # 7:45

Takes a phrase from this clock and returns the time, as h:mm on a
twelve-hour face.

=head2 name, title, function, description, url, hours

The values from the file. C<hours> returns a new list reference each
time, so changing it does not change the clock. C<description> and
C<url> are undef if the file does not have them.

=head1 EXPORTS

    use Acme::Time::Clock qw(sushi donut);

Each clock named on the C<use> line gives you its function:
C<sushitime> and C<donuttime> here. A plain C<use Acme::Time::Clock>
exports nothing.

=head1 ERRORS

All errors croak, and the message points at your code.

=over 4

=item new() needs a clock name

=item No clock named '...'. The clocks are: ...

There is no clock file with that name on C<@INC>. The message lists the
ones there are.

=item from_file() needs a file name

=item Cannot read clock file ...

=item Clock file ... is not valid JSON: ...

=item Clock file ... must hold a JSON object, not a list or a value

=item Clock file ...: ...

The file is JSON, but something in it is wrong: a missing or unknown
key, a name that does not match the file name, the wrong number of
hours, an empty hour, an hour with "past" or "before" in it, or the same
hour twice. The message says which.

=item Clocks '...' and '...' both export ...

Two clocks on one C<use> line have the same function name. The dim sum
and sushi clocks both use C<sushitime>, for example. Use one of them
with C<new> instead.

=item Bad times and phrases

Are the same as for L<Acme::Time::Asparagus/ERRORS>.

=back

=head1 BUGS/ToDo

There is no Manju clock yet. Noriko makes one.

=head1 SUPPORT

You're kidding, right? Stop being so silly!

=head1 SEE ALSO

L<Acme::Time::Asparagus>, L<Acme::Time::FooClock>, L<veggietime>,
L<https://www.sushiclock.com/>

=head1 AUTHOR

	Rich 'DrBacchus' Bowen
	CPAN ID: RBOW
	rbowen@rcbowen.com
    http://www.DrBacchus.com/

=head1 LICENSE

Copyright 2002-2026 Rich Bowen.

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

# }}}

'Ebi past Ika';
