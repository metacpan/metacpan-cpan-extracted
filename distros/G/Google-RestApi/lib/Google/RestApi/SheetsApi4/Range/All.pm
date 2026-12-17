package Google::RestApi::SheetsApi4::Range::All;

# TODO: getting and setting values is tested, formatting requests are not.

our $VERSION = '2.2.9';

use Google::RestApi::Setup;

use parent 'Google::RestApi::SheetsApi4::Range';

sub new {
  my $class = shift;
  state $check = signature(
    bless => !!0,
    named => [
      worksheet => HasMethods[qw(api worksheet_name)],
      dim       => DimColRow, { default => 'row' },
    ],
  );
  my $self = $check->(@_);
  $self->{dim} = dims_any($self->{dim});   # convert internally to COLUMN | ROW
  return bless $self, $class;
}

# quoted like the worksheet part of every other range ('Sheet1'!A1).
sub range {
  my $self = shift;
  my $name = $self->worksheet_name();
  return "'$name'";
}

sub is_other_inside { 1; }

1;

__END__

=head1 NAME

Google::RestApi::SheetsApi4::Range::All - Represents an the Range of an entire Worksheet.

=head1 DESCRIPTION

A Range::All object modifies the behaviour of the parent Range object
to return the entire worksheet as the range.

Getting and setting values is tested. Formatting requests have not been
tested yet.

See the description and synopsis at Google::RestApi::SheetsApi4.

=head1 AUTHORS

=over

=item

Robin Murray nibor.yarrum+cpan@gmail.com

=back

=head1 COPYRIGHT

Copyright (c) 2019-2026 Robin Murray. All rights reserved.

This program is free software; you may redistribute it and/or modify it under the same terms as Perl itself.
