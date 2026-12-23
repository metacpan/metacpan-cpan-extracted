package WebService::OEIS;
our $AUTHORITY = 'cpan:GENE';

# ABSTRACT: Access to the On-Line Encyclopedia of Integer Sequences

use v5.36;
use HTTP::Tiny;
use JSON::MaybeXS qw(decode_json);
use Exporter 'import';

our @EXPORT = qw(oeis);

our $VERSION = '0.0100';



sub oeis ($sequence, $to = -1) {
    my $URL = 'https://oeis.org/search?q=id:%s&fmt=json';

    $sequence = sprintf 'A%06d', $sequence if $sequence =~ /^[0-9]/;
    die "Invalid sequence id '$sequence'\n" unless $sequence =~ /^[AB][0-9]{6}$/;

    my $http = HTTP::Tiny->new(agent => 'Mozilla/5.0 (compatible; OEIS.pm)');
    my $res  = $http->get(sprintf $URL, $sequence);

    die "Fetching $sequence failed: $res->{status} $res->{reason}\n"
        unless $res->{success};

    my $json    = decode_json($res->{content});
    my $results = ref $json eq 'ARRAY' ? $json : $json->{results};
    my $entry   = ($results // [])->[0] // die "Sequence $sequence not found\n";

    my @values = split /\s*,\s*/, $entry->{data} // '';

    if ($to > @values && eval "require OEIS::$sequence; 1") {
        @values = "OEIS::$sequence"->new->init(\@values)->oeis($to);
    }
    elsif ($to >= 0 && $to < @values) {
        splice @values, $to;
    }

    return @values;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WebService::OEIS - Access to the On-Line Encyclopedia of Integer Sequences

=head1 VERSION

version 0.0100

=head1 SYNOPSIS

  use WebService::OEIS qw(oeis);
  my @oeis = oeis(40); # A000040 primes

=head1 DESCRIPTION

C<WebService::OEIS> provides access to the On-Line Encyclopedia of
Integer Sequences.

=head1 FUNCTIONS

=head2 oeis

  $oeis = oeis($seq, $limit);

Grab B<limit> terms for the B<seq>uence identifier.

=head1 SEE ALSO

L<Another::Module>

L<http://somewhere>

=head1 AUTHOR

Gene Boggs <gene.boggs@gmail.com>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Gene Boggs.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
