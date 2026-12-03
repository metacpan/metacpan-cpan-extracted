package PDF::ISO32000::Audit;

use 5.014;
use strict;
use warnings;
use Carp qw(croak);
use Digest::SHA qw(sha256_hex);
use PDF::ISO32000::Audit::PDFUA;
use PDF::ISO32000::Audit::Incremental;
use PDF::ISO32000::Audit::CycloneDX;

our $VERSION = '1.00';

sub new {
    my ($class, %opts) = @_;
    return bless {
        max_scan_bytes => $opts{max_scan_bytes} || 0,
    }, $class;
}

sub inspect_file {
    my ($self, $path) = @_;
    croak "File path required" unless defined $path && length $path;
    open my $fh, '<:raw', $path or croak "Cannot open '$path': $!";
    local $/;
    my $bytes = <$fh>;
    close $fh;
    return $self->inspect_bytes($bytes, filename => $path);
}

sub inspect_bytes {
    my ($self, $bytes, %opts) = @_;
    croak "PDF byte buffer required" unless defined $bytes;

    my $len = length($bytes);
    my $sha256 = sha256_hex($bytes);
    my $filename = defined $opts{filename} ? $opts{filename} : 'memory.pdf';

    # 1. ISO 32000-1 Section 7.5.2 File Header Inspection
    my $header_window = substr($bytes, 0, $len < 1024 ? $len : 1024);
    my ($pdf_version, $header_offset);
    if ($header_window =~ /%PDF-(\d+\.\d+)/) {
        $pdf_version   = $1;
        $header_offset = $-[0];
    }

    my $has_binary_marker = 0;
    if (defined $header_offset) {
        my $after_header = substr($header_window, $header_offset, 128);
        if ($after_header =~ /%PDF-\d+\.\d+\r?\n%([^\r\n]{4,})/s) {
            my $comment_bytes = $1;
            my $high_bits = () = $comment_bytes =~ /[\x80-\xFF]/g;
            $has_binary_marker = 1 if $high_bits >= 4;
        }
    }

    # 2. Linearization ("Fast Web View") & Cross-Reference Architecture
    my $head_4k = substr($bytes, 0, $len < 4096 ? $len : 4096);
    my $is_linearized = ($head_4k =~ /\/Linearized\s+\d/) ? 1 : 0;

    my $classic_xref_count = () = $bytes =~ /(?:^|\r|\n)xref\s*(?:\r|\n)/g;
    my $xref_stream_count  = () = $bytes =~ /\/Type\s*\/XRef\b/g;
    my @startxrefs;
    while ($bytes =~ /startxref\s+(\d+)/g) {
        push @startxrefs, int($1);
    }

    # 3. Document Info & XMP Metadata Extraction
    my $info = _extract_info_metadata($bytes);

    # 4. Active Content & Potential Security Risk Signals (ISO 32000-2)
    my @risk_flags;
    push @risk_flags, 'JavaScript'     if $bytes =~ /\/(?:JavaScript|JS)\s*(?:\(|<|<<|\d+\s+\d+\s+R)/;
    push @risk_flags, 'OpenAction'     if $bytes =~ /\/OpenAction\s*(?:<<|\[|\d+\s+\d+\s+R)/;
    push @risk_flags, 'AdditionalAct'  if $bytes =~ /\/AA\s*(?:<<|\d+\s+\d+\s+R)/;
    push @risk_flags, 'LaunchAction'   if $bytes =~ /\/S\s*\/Launch\b/;
    push @risk_flags, 'EmbeddedFiles'  if $bytes =~ /\/EmbeddedFiles\s*(?:<<|\d+\s+\d+\s+R)/;
    push @risk_flags, 'RichMedia'      if $bytes =~ /\/Subtype\s*\/RichMedia\b/;
    push @risk_flags, 'XFAForms'       if $bytes =~ /\/XFA\s*(?:\[|\(|<|\d+\s+\d+\s+R)/;
    push @risk_flags, 'URIAction'      if $bytes =~ /\/URI\s*(?:\(|<)/;
    my $has_acroform = ($bytes =~ /\/AcroForm\b/) ? 1 : 0;

    # 5. Page Count Estimation (Leaf /Type /Page excluding /Type /Pages)
    my $page_objects = () = $bytes =~ /\/Type\s*\/Page(?![a-zA-Z])/g;

    # 6. Delegate specialized ISO 14289-1 (PDF/UA-1), Incremental & CycloneDX analyses
    my $pdfua       = PDF::ISO32000::Audit::PDFUA->audit_bytes($bytes);
    my $incremental = PDF::ISO32000::Audit::Incremental->analyze_bytes($bytes);
    my $crypto      = PDF::ISO32000::Audit::CycloneDX->detect_encryption($bytes);

    return {
        valid_pdf           => defined($pdf_version) ? 1 : 0,
        filename            => $filename,
        size_bytes          => $len,
        sha256              => $sha256,
        pdf_version         => $pdf_version,
        header_offset       => $header_offset,
        binary_comment_mark => $has_binary_marker,
        is_linearized       => $is_linearized,
        page_count_estimate => $page_objects,
        xref => {
            classic_tables => $classic_xref_count,
            xref_streams   => $xref_stream_count,
            startxref_list => \@startxrefs,
        },
        metadata            => $info,
        security => {
            encrypted      => $crypto->{encrypted},
            encryption     => $crypto,
            has_acroform   => $has_acroform,
            active_content => \@risk_flags,
        },
        incremental         => $incremental,
        pdfua               => $pdfua,
    };
}

sub generate_cyclonedx_sbom {
    my ($self, $bytes, %opts) = @_;
    my $audit = $self->inspect_bytes($bytes, %opts);
    return PDF::ISO32000::Audit::CycloneDX->build_sbom($audit);
}

sub sanitize_incremental {
    my ($self, $bytes) = @_;
    return PDF::ISO32000::Audit::Incremental->strip_incremental_updates($bytes);
}

sub _extract_info_metadata {
    my ($bytes) = @_;
    my %meta;
    for my $key (qw(Title Author Subject Keywords Creator Producer CreationDate ModDate Trapped)) {
        if ($bytes =~ /\/$key\s*\(([^)\\]*(?:\\.[^)\\]*)*)\)/s) {
            my $val = $1;
            $val =~ s/\\([()\\])/$1/g;
            $val =~ s/\\n/\n/g;
            $val =~ s/\\r/\r/g;
            $meta{lc($key)} = $val;
        }
        elsif ($bytes =~ /\/$key\s*<([0-9A-Fa-f\s]+)>/s) {
            my $hex = $1;
            $hex =~ s/\s+//g;
            $meta{lc($key)} = _decode_pdf_hex_string($hex);
        }
    }
    if ($bytes =~ /<pdfaid:part>\s*(\d+)\s*<\/pdfaid:part>/i) {
        $meta{pdfa_part} = int($1);
    }
    if ($bytes =~ /<pdfuaid:part>\s*(\d+)\s*<\/pdfuaid:part>/i) {
        $meta{pdfua_xmp_part} = int($1);
    }
    return \%meta;
}

sub _decode_pdf_hex_string {
    my ($hex) = @_;
    $hex .= '0' if length($hex) % 2;
    my $raw = pack('H*', $hex);
    if (substr($raw, 0, 2) eq "\xFE\xFF") {
        # UTF-16BE BOM decode to UTF-8 safe ASCII/Latin fallback or UTF-8
        my $u16 = substr($raw, 2);
        my $out = '';
        for (my $i = 0; $i + 1 < length($u16); $i += 2) {
            my $cp = unpack('n', substr($u16, $i, 2));
            $out .= chr($cp);
        }
        utf8::encode($out);
        return $out;
    }
    return $raw;
}

1;

__END__

=encoding utf8

=head1 NAME

PDF::ISO32000::Audit - Pure-Perl ISO 32000 PDF binary inspector, ISO 14289-1 (PDF/UA-1) accessibility auditor, incremental-update sanitizer, and ECMA-424 CycloneDX v1.6 SBOM/CBOM generator

=head1 SYNOPSIS

    use PDF::ISO32000::Audit;

    my $auditor = PDF::ISO32000::Audit->new();
    my $report  = $auditor->inspect_file('contract.pdf');

    printf "PDF %s (%d bytes, %d pages)\n",
        $report->{pdf_version}, $report->{size_bytes}, $report->{page_count_estimate};

    printf "PDF/UA-1 Accessibility Score: %d/100 (Compliant: %s)\n",
        $report->{pdfua}{score},
        $report->{pdfua}{is_pdfua_candidate} ? 'YES' : 'NO';

    if ($report->{incremental}{has_incremental_updates}) {
        printf "Warning: %d incremental revisions detected!\n",
            $report->{incremental}{revision_count};
        my $baseline_pdf = $auditor->sanitize_incremental($raw_bytes);
    }

    # Generate ECMA-424 CycloneDX v1.6 Document SBOM + Cryptographic BOM JSON
    my $cdx_json = $auditor->generate_cyclonedx_sbom($raw_bytes, filename => 'contract.pdf');

=head1 DESCRIPTION

C<PDF::ISO32000::Audit> is a zero-XS, pure-Perl toolkit for deterministic binary
inspection of Portable Document Format (ISO 32000-1 / ISO 32000-2) streams without
requiring external C libraries or third-party CPAN dependencies.

It addresses four high-priority document engineering workflows:

=over 4

=item * B<ISO 32000 Binary & Cross-Reference Inspection>

Validates file headers (C<%PDF-1.x> / C<%PDF-2.0>), high-bit binary comment
markers (ISO 32000-1 Section 7.5.2), Linearized Fast Web View dictionaries,
classic C<xref> tables vs. compressed C</Type /XRef> streams, and active-content
security vectors (C</JavaScript>, C</OpenAction>, C</Launch>, C</EmbeddedFiles>, C</XFA>).

=item * B<ISO 14289-1 (PDF/UA-1) & Matterhorn Protocol Accessibility Auditing>

Via L<PDF::ISO32000::Audit::PDFUA>, checks tagged PDF structure trees
(C</StructTreeRoot>), C</MarkInfo << /Marked true >>>, C<pdfuaid:part> XMP
identifiers, BCP 47 natural language declarations (C</Lang>), document title
display preferences (C</DisplayDocTitle true>), and logical tab order (C</Tabs /S>).

=item * B<Incremental-Update Forensics & Baseline Sanitization>

Via L<PDF::ISO32000::Audit::Incremental>, maps every C<%%EOF> boundary offset in
multi-revision PDFs to detect unflattened redactions or residual objects from
earlier saves, and extracts clean baseline revisions.

=item * B<ECMA-424 CycloneDX v1.6 Document SBOM & CBOM Generation>

Via L<PDF::ISO32000::Audit::CycloneDX>, inspects C</Encrypt> security handlers
(RC4-40, RC4-128, AES-128-CBC, AES-256-CBC) and emits standards-compliant
CycloneDX v1.6 JSON manifests with SHA-256 integrity hashes.

=back

=head1 METHODS

=head2 new(%options)

Creates a new auditor instance.

=head2 inspect_file($filepath)

Reads C<$filepath> in raw binary mode and returns a structured hashref report.

=head2 inspect_bytes($pdf_bytes, filename => $name)

Analyzes an in-memory scalar containing raw PDF bytes and returns the audit hashref.

=head2 generate_cyclonedx_sbom($pdf_bytes, filename => $name)

Returns a formatted ECMA-424 CycloneDX v1.6 JSON string containing document component
metadata and cryptographic algorithm properties (CBOM).

=head2 sanitize_incremental($pdf_bytes)

Truncates trailing incremental updates after the initial baseline C<%%EOF> marker,
returning the original revision byte stream.

=head1 SEE ALSO

=over 4

=item * L<PDF::ISO32000::Audit::PDFUA>

=item * L<PDF::ISO32000::Audit::Incremental>

=item * L<PDF::ISO32000::Audit::CycloneDX>

=item * Browser-based interactive reference suite: L<https://utilvo.com/pdf-tools> and L<https://utilvo.com/pdf-tools/pdf-accessibility-checker>

=item * ISO 32000-2:2020 (Document management — Portable document format — Part 2: PDF 2.0)

=item * ISO 14289-1:2014 (Document management applications — Electronic document file format enhancement for accessibility — Part 1: Use of ISO 32000-1 (PDF/UA-1))

=back

=head1 AUTHOR

Islam Ayoub (UTILVO) E<lt>info@utilvo.comE<gt>

=head1 LICENSE AND COPYRIGHT

Copyright (c) 2026 Islam Ayoub / Utilvo.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself (Artistic License 2.0 or GNU General Public License v1+).

=cut
