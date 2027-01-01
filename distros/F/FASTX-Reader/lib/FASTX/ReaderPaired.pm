package FASTX::ReaderPaired;
#ABSTRACT: Warning, Experimental Paired-End FASTQ files reader, based on FASTX::Reader.

use 5.012;
use warnings;
use Carp qw(confess cluck);
use FASTX::Reader;
use File::Basename;
$FASTX::ReaderPaired::VERSION = $FASTX::Reader::VERSION;

my $for_suffix_re = '(/1|_R?1)';
my $rev_suffix_re = '(/2|_R?2)';


sub new {

    # Instantiate object
    my ($class, $args) = @_;

    my %accepted_parameters = (
      'filename' => 1,
      'tag1' => 1,
      'tag2' => 1,
      'rev' => 1,
      'interleaved' => 1,
      'nocheck' => 1,
      'revcompl' => 1,
      'verbose'  => 1,
    );

    my $valid_attributes = join(', ', keys %accepted_parameters);

    if ($args) {
      for my $parameter (keys %{ $args} ) {
        confess("Attribute <$parameter> is not expected. Valid attributes are: $valid_attributes\n")
          if (! $accepted_parameters{$parameter} );
      }
    } else {
      $args->{filename} = '{{STDIN}}';
    }

    my $self = {
        filename    => $args->{filename},
        rev         => $args->{rev},
        interleaved => $args->{interleaved} // 0,
        tag1        => $args->{tag1},
        tag2        => $args->{tag2},
        nocheck     => $args->{nocheck} // 0,
        revcompl    => $args->{revcompl} // 0,
        verbose     => $args->{verbose} // 0,
        status      => 1,
    };


    my $object = bless $self, $class;

    # Required to read STDIN?
    if ($self->{filename} eq '{{STDIN}}' or not $self->{filename}) {
      $self->{interleaved} = 1;
      $self->{stdin} = 1;
    }

    if ($self->{interleaved}) {
      # Decode interleaved
      if ($self->{stdin}) {
        $self->{R1} = FASTX::Reader->new({ filename => '{{STDIN}}' });
      } else {
        $self->{R1} = FASTX::Reader->new({ filename => "$self->{filename}"});
      }
    } else {
      # Decode PE
      if ( ! defined $self->{rev} ) {

        # Auto calculate reverse (R2) filename
        my $rev = basename($self->{filename});

        if (defined $self->{tag1} and defined $self->{tag2}) {
          $rev =~s/$self->{tag1}/$self->{tag2}/;
          $rev = dirname($self->{filename}) . '/' . $rev;
        } else {

          $rev =~s/_R1/_R2/;
          say STDERR "R2 not provided, autoguess (_R1/_R2): $rev" if ($self->{verbose});
          if ($rev eq basename($self->{filename}) ) {
              $rev =~s/_1\./_2./;
              say STDERR "R2 not provided for $self->{filename}, now autoguess (_1/_2): $rev" if ($self->{verbose});
          }

          $rev = dirname($self->{filename}) . '/' . $rev;
        }

        if (not -e $rev)  {
          # TO DEFINE: confess("ERROR: The rev file for '$self->{filename}' was not found in '$rev'\n");
          say STDERR "WARNING: Pair not specified and R2 \"$rev\" not found for R1 \"$self->{filename}\":\n trying parsing as interleaved.\n";
          $self->{interleaved} = 1;
          $self->{nocheck} = 0;
        } elsif ($self->{filename} eq $rev) {
          say STDERR "WARNING: Pair not specified for \"$self->{filename}\":\n trying parsing as interleaved.\n";
          $self->{interleaved} = 1;
          $self->{nocheck} = 0;
        } else {
          $self->{rev} = $rev;
        }

      }

      $self->{R1}  = FASTX::Reader->new({ filename => "$self->{filename}"});
      $self->{R2}  = FASTX::Reader->new({ filename => "$self->{rev}"})
        if (not $self->{interleaved});

    }


    return $object;
}



sub getReads {
  my $self   = shift;
  #my ($fh, $aux) = @_;
  #@<instrument>:<run number>:<flowcell ID>:<lane>:<tile>:<x-pos>:<y-pos>:<UMI> <read>:<is filtered>:<control number>:<index>
  my $pe;
  my $r1;
  my $r2;

  if ($self->{interleaved}) {
    $r1 = $self->{R1}->getRead();
    $r2 = $self->{R1}->getRead();
  } else {
    $r1 = $self->{R1}->getRead();
    $r2 = $self->{R2}->getRead();
  }

  if (!defined $r1 && !defined $r2) {
    return;
  } elsif (!defined $r1 || !defined $r2) {
    my $r = defined $r1 ? ($r1->{name} // 'unknown') : ($r2->{name} // 'unknown');
    $self->{error}  = "Premature termination, missing read mate for \"$r\"";
    $self->{status} = 0;
    return;
  }

  # ReaderPaired is FASTQ-only: always require quality strings
  if (not $r1->{qual} or not $r2->{qual}) {
    confess("FASTX::ReaderPaired requires FASTQ input: missing quality for read \""
        . ($r1->{name} // $r2->{name}) . "\"\n");
  }

  # Strip PE suffixes to get the canonical pair name (always, for consistent output)
  (my $pe_name = $r1->{name}) =~ s/${for_suffix_re}$//;

  if ($self->{nocheck} != 1) {
    (my $name_2 = $r2->{name}) =~ s/${rev_suffix_re}$//;
    if ($pe_name ne $name_2) {
      confess("Read name mismatch in PE pair:\n  R1: $r1->{name}\n  R2: $r2->{name}\n");
    }
  }

  $pe->{name} = $pe_name;
  $pe->{seq1} = $r1->{seq};
  $pe->{qual1} = $r1->{qual};

  if ($self->{revcompl}) {
    $pe->{seq2} = _rc( $r2->{seq} );
    $pe->{qual2} = reverse( $r2->{qual} );
  } else {
    $pe->{seq2} = $r2->{seq};
    $pe->{qual2} = $r2->{qual};
  }

  $pe->{comment1} = $r1->{comment};
  $pe->{comment2} = $r2->{comment};

  return $pe;

}





sub next {
  my $self = shift;
  return $self->getReads();
}

sub _rc {
  my $sequence = shift @_;
  $sequence = reverse($sequence);
  $sequence =~tr/ACGTNRYSWKMBDHVacgtnryswkmbdhv/TGCANYRSWMKVHDBtgcanyrswmkvhdb/;
  return $sequence;
}
1;

__END__

=pod

=encoding UTF-8

=head1 NAME

FASTX::ReaderPaired - Warning, Experimental Paired-End FASTQ files reader, based on FASTX::Reader.

=head1 VERSION

version 1.18.0

=head1 SYNOPSIS

  use FASTX::ReaderPaired;

  my $reader = FASTX::ReaderPaired->new({
      filename => '/path/to/sample_R1.fastq.gz',
      rev      => '/path/to/sample_R2.fastq.gz',
  });

  while (my $pe = $reader->getReads()) {
      print $pe->{name}, "\t", $pe->{seq1}, "\t", $pe->{seq2}, "\n";
  }

B<Note:> This module is FASTQ-only. Both R1 and R2 must have quality strings;
passing FASTA input raises an error.

=head1 METHODS

=head2 new(\%args)

Initialise a paired-end reader. Accepted keys:

=over 4

=item B<filename>

Path to the R1 (forward) file. Required unless reading from STDIN.
Gzipped files (C<.gz>) are supported.

=item B<rev>

Path to the R2 (reverse) file. If omitted, the module tries to derive it by
substituting C<_R1> → C<_R2> or C<_1.> → C<_2.> in the R1 filename.
If neither is found the file is parsed as interleaved.

=item B<interleaved>

Set to C<1> to treat a single file (or STDIN) as an interleaved paired-end
stream: even reads are R1, odd reads are R2.

=item B<tag1> / B<tag2>

Custom string substitution for auto-detecting the R2 filename.
If both are set, C<tag1> is replaced with C<tag2> in the R1 basename to
derive the R2 path (overrides the default C<_R1>→C<_R2> heuristic).

=item B<nocheck>

Set to C<1> to disable read-name matching between R1 and R2.
By default C<getReads()> confesses when the base names differ.
Quality checking is I<not> affected: both mates must always have quality strings.

=item B<revcompl>

Set to C<1> to return R2 as its reverse complement (sequence reversed and
complemented, quality string reversed). Supports full IUPAC ambiguity codes
including C<N>.

=item B<verbose>

Set to C<1> to print informational messages to STDERR (e.g. when R2 is
auto-detected or the reader falls back to interleaved mode).

=back

  # Explicit R1/R2
  my $reader = FASTX::ReaderPaired->new({
      filename => $file_R1,
      rev      => $file_R2,
  });

  # Auto-detect R2 from R1 filename
  my $reader = FASTX::ReaderPaired->new({ filename => $file_R1 });

  # Interleaved file or STDIN
  my $reader = FASTX::ReaderPaired->new({ filename => $file, interleaved => 1 });
  my $stdin  = FASTX::ReaderPaired->new();   # STDIN, interleaved assumed

=head2 getReads()

Returns the next pair of sequences as a hashref, or C<undef> at end-of-file or
on error.

On B<premature EOF> (one mate missing), returns C<undef>, sets
C<< $reader->{error} >> to a description of the problem, and sets
C<< $reader->{status} >> to C<0>.

Both mates must be FASTQ records. If either lacks a quality string the method
confesses immediately.

The returned hashref has the following keys:

=over 4

=item I<name>

The canonical read name with any PE suffix stripped (C</1>, C<_1>, C<_R1>,
C</2>, C<_2>, C<_R2>). This is consistent regardless of whether C<nocheck>
is set.

=item I<comment1> and I<comment2>

Any text after the first whitespace in the header of R1 and R2 respectively.

=item I<seq1> and I<seq2>

Sequence strings for R1 and R2. If C<revcompl =E<gt> 1> was set, C<seq2> is
returned as the reverse complement of the raw R2 sequence (full IUPAC support,
including C<N>).

=item I<qual1> and I<qual2>

Quality strings for R1 and R2. If C<revcompl =E<gt> 1> was set, C<qual2> is
the reverse of the raw R2 quality string.

=back

=head2 next()

Alias for C<getReads()>. Provided for consistency with C<FASTX::Reader>.

  while (my $pe = $reader->next()) { ... }

=head1 ERROR HANDLING

After a successful read loop C<< $reader->{status} >> is C<1> and
C<< $reader->{error} >> is not set.  After a premature EOF both fields
are updated: C<status> is set to C<0> and C<error> contains a human-readable
message.

  while (my $pe = $reader->getReads()) { ... }
  if ($reader->{status} == 0) {
      warn "Incomplete pair: ", $reader->{error}, "\n";
  }

=head1 SEE ALSO

=over 4

=item L<FASTX::Reader>

The FASTA/FASTQ parser this module is based on.

=item L<FASTX::Seq>

Sequence object returned by C<FASTX::Reader::next()>.

=back

=head1 AUTHOR

Andrea Telatin <andrea@telatin.com>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2019 by Andrea Telatin.

This is free software, licensed under:

  The MIT (X11) License

=cut
