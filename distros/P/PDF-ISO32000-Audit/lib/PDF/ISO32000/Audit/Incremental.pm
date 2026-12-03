package PDF::ISO32000::Audit::Incremental;

use 5.014;
use strict;
use warnings;
use Carp qw(croak);
use Digest::SHA qw(sha256_hex);

our $VERSION = '1.00';

sub analyze_bytes {
    my ($class, $bytes) = @_;
    $bytes = '' unless defined $bytes;

    my @revisions;
    my $prev_end = 0;
    my $rev_num  = 0;

    while ($bytes =~ /%%EOF(?:\r\n|\r|\n)?/g) {
        my $eof_end = $+[0];
        $rev_num++;
        my $slice = substr($bytes, 0, $eof_end);
        my $delta = substr($bytes, $prev_end, $eof_end - $prev_end);
        my $modified_objs = () = $delta =~ /\b\d+\s+\d+\s+obj\b/g;

        push @revisions, {
            revision        => $rev_num,
            start_offset    => $prev_end,
            end_offset      => $eof_end,
            delta_bytes     => $eof_end - $prev_end,
            cumulative_size => $eof_end,
            modified_objs   => $modified_objs,
            revision_sha256 => sha256_hex($slice),
        };
        $prev_end = $eof_end;
    }

    my $trailing_bytes = length($bytes) - $prev_end;

    return {
        revision_count          => scalar(@revisions),
        has_incremental_updates => (scalar(@revisions) > 1) ? 1 : 0,
        trailing_bytes_after_eof => $trailing_bytes > 0 ? $trailing_bytes : 0,
        revisions               => \@revisions,
    };
}

sub rollback_to_revision {
    my ($class, $bytes, $target_rev) = @_;
    croak "PDF bytes required" unless defined $bytes;
    $target_rev = 1 unless defined $target_rev;
    croak "Revision must be >= 1" if $target_rev < 1;

    my $analysis = $class->analyze_bytes($bytes);
    my $revs = $analysis->{revisions};
    croak "No %%EOF markers found in PDF stream" unless @$revs;
    croak "Requested revision $target_rev exceeds revision count " . scalar(@$revs)
        if $target_rev > scalar(@$revs);

    my $end_offset = $revs->[$target_rev - 1]{end_offset};
    return substr($bytes, 0, $end_offset);
}

sub strip_incremental_updates {
    my ($class, $bytes) = @_;
    return $class->rollback_to_revision($bytes, 1);
}

1;

__END__

=encoding utf8

=head1 NAME

PDF::ISO32000::Audit::Incremental - Detect and sanitize ISO 32000 incremental-update PDF revisions

=head1 SYNOPSIS

    use PDF::ISO32000::Audit::Incremental;

    my $info = PDF::ISO32000::Audit::Incremental->analyze_bytes($pdf_bytes);
    if ($info->{has_incremental_updates}) {
        my $clean_v1 = PDF::ISO32000::Audit::Incremental->strip_incremental_updates($pdf_bytes);
    }

=head1 DESCRIPTION

Maps every C<%%EOF> marker in a PDF document to uncover appended incremental-save
revisions (which frequently preserve unredacted text or metadata in prior byte ranges)
and supports deterministic rollback to any baseline revision.

=cut
