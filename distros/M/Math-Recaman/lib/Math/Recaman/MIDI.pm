package Math::Recaman::MIDI;

use 5.010;
use strict;
use warnings;

use Carp qw(croak);

our $VERSION = '1.7';

our %FLAGS = map { $_ => 1 } qw(tempo);

=encoding utf8

=head1 NAME

Math::Recaman::MIDI - play a number sequence as a MIDI file

=head1 SYNOPSIS

    use Math::Recaman qw(recaman);
    use Math::Recaman::MIDI;

    my $midi = Math::Recaman::MIDI->render(
        sequence => \&recaman,
        target   => 2000,
        flags    => { tempo => 120 },
    );

=head1 DESCRIPTION

Turns each number of a sequence into a note, the number modulo 127.

Needs the L<MIDI::Simple> module from CPAN.

=head1 METHODS

=head2 render %options

Returns the MIDI file as a string of bytes. Takes these options:

=over 4

=item sequence

A code reference to a sequence function which takes a target and a callback, such as
L<Math::Recaman/recaman>. Required.

=item target

How many numbers of the sequence to play. Required.

=item comment

Optional text to put in a text event at the start of the file.

=item flags

A hash reference of options. The only one is C<tempo>, as documented under C<FLAGS> in L<recaman>.
An unknown flag is an error.

=back

=cut

sub render {
  my $class = shift;
  my %opts  = @_;
  my $func   = $opts{sequence} or croak "No sequence given";
  my $target = $opts{target};
  my %flags  = %{ $opts{flags} || {} };

  require MIDI::Simple;

  for my $flag (sort keys %flags) {
    croak "Unknown flag '$flag'" unless $FLAGS{$flag};
  }
  croak "Invalid tempo '$flags{tempo}': it must be a whole number greater than 0"
    if defined $flags{tempo} && $flags{tempo} !~ m!^\s*[1-9]\d*\s*$!;

  my $midi = MIDI::Simple->new_score();
  # The default tempo is 96
  # Setting the tempo to 120 was interesting and matches what the oeis-to-midi script does
  # https://github.com/synchronometry/OEIS-to-MIDI
  # https://oeis.org/play?seq=A005132
  $midi->set_tempo($flags{tempo}) if $flags{tempo};
  $midi->text_event("Representation of Recamán's sequence for the first $target notes");
  $midi->text_event($opts{comment}) if defined $opts{comment};

  $func->($target, sub {
    my $num = shift;
    $midi->n("n".($num%127));
  });

  open(my $fh, '>', \my $data) or croak "Couldn't write MIDI to memory: $!";
  binmode($fh);
  $midi->write_score($fh);
  close($fh);
  return $data;
}

=head1 AUTHOR

Simon Wistow, C<< <simon at thegestalt.org> >>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2024 by Simon Wistow.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut

1;
