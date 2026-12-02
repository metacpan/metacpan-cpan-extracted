package RF::LTE::EARFCN::Entry;
use strict;
use warnings;
use base qw{Package::New};

our $VERSION = '0.04';

=head1 NAME

RF::LTE::EARFCN::Entry - Object Model for a Table 5.7.3-1 entry

=head1 SYNOPSIS

  use RF::LTE::EARFCN;
  my $obj  = RF::LTE::EARFCN::Entry->new(entry=>[...]);
  my $band = $obj->band;

=head1 DESCRIPTION

An object for a single Table 5.7.3-1 entry in section 5.7.3 of ETSI TS 136 101 V17.6.0 (2022-08).

=head1 METHODS

=head2 new

=head1 PROPERTIES

=head2 entry

Returns the array reference of this table entry directly from Table 5.7.3-1.

=cut

sub entry           { shift->{'entry'}  }; #ISA ARRAY

=head2 band

Returns the E-UTRA Operating Band of this table entry.

=cut

sub band            { shift->entry->[0] };

=head2 fdl_low

Returns the lowest frequency of the downlink operating band of this table entry in MHz.

Unit of Measure: MHz

=cut

sub fdl_low         { shift->entry->[1] };

=head2 noffs_dl

Returns the Offset used for calculating downlink EARFCN of this single table entry.

=cut

sub noffs_dl        { shift->entry->[2] };

=head2 range_ndl_lower

Returns the lower range downlink EARFCNs of this single table entry.

=cut

sub range_ndl_lower { shift->noffs_dl   };

=head2 range_ndl_upper

Returns the upper range downlink EARFCNs of this single table entry.

=cut

sub range_ndl_upper { shift->entry->[3] };

=head2 ful_low

Returns the lowest frequency of the uplink operating band of this table entry in MHz.

Unit of Measure: MHz

=cut

sub ful_low         { shift->entry->[4] };

=head2 noffs_ul

Returns the offset used for calculating uplink EARFCN of this single table entry.

=cut

sub noffs_ul        { shift->entry->[5] };

=head2 range_nul_lower

Returns the lower range uplink EARFCNs of this single table entry.

=cut

sub range_nul_lower { shift->noffs_ul   };

=head2 range_nul_upper

Returns the upper range uplink EARFCNs of this single table entry.

=cut

sub range_nul_upper { shift->entry->[6] };

=head1 SEE ALSO

L<https://www.etsi.org/deliver/etsi_ts/136100_136199/136101/17.06.00_60/ts_136101v170600p.pdf>

=head1 AUTHOR

Michael R. Davis

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2026 by Michael R. Davis

License: MIT

=cut

1;

