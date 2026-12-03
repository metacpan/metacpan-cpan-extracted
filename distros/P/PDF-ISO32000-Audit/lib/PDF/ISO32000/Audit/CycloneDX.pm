package PDF::ISO32000::Audit::CycloneDX;

use 5.014;
use strict;
use warnings;
use JSON::PP ();
use Digest::SHA qw(sha256_hex);

our $VERSION = '1.00';

sub detect_encryption {
    my ($class, $bytes) = @_;
    $bytes = '' unless defined $bytes;

    if ($bytes !~ /\/Encrypt\b/) {
        return {
            encrypted => JSON::PP::false,
            algorithm => 'NONE',
            standard  => 'Unencrypted ISO 32000 Stream',
            key_bits  => 0,
        };
    }

    my $v = ($bytes =~ /\/Filter\s*\/Standard[^>]*\/V\s+(\d+)/s || $bytes =~ /\/V\s+(\d+)/) ? int($1) : 0;
    my $r = ($bytes =~ /\/Filter\s*\/Standard[^>]*\/R\s+(\d+)/s || $bytes =~ /\/R\s+(\d+)/) ? int($1) : 0;
    my $len = ($bytes =~ /\/Length\s+(\d+)/) ? int($1) : 0;

    my ($algo, $bits) = ('PDF-Standard-Security', 128);
    if ($v >= 5 || $bytes =~ /\/CFM\s*\/AESV3\b/) {
        ($algo, $bits) = ('AES-256-CBC', 256);
    }
    elsif ($v == 4 && $bytes =~ /\/CFM\s*\/AESV2\b/) {
        ($algo, $bits) = ('AES-128-CBC', 128);
    }
    elsif ($v == 1) {
        ($algo, $bits) = ('RC4-40', 40);
    }
    elsif ($v == 2 || $v == 4) {
        $bits = ($len >= 40 && $len <= 256) ? $len : 128;
        $algo = "RC4-$bits";
    }

    return {
        encrypted      => JSON::PP::true,
        algorithm      => $algo,
        key_bits       => $bits,
        handler_v      => $v,
        handler_r      => $r,
        quantum_safe   => ($bits >= 256) ? JSON::PP::true : JSON::PP::false,
    };
}

sub build_sbom {
    my ($class, $audit) = @_;
    my $serial_seed = sha256_hex(($audit->{sha256} // '') . ':cyclonedx:1.6');
    my $uuid = sprintf(
        '%s-%s-4%s-a%s-%s',
        substr($serial_seed, 0, 8),
        substr($serial_seed, 8, 4),
        substr($serial_seed, 13, 3),
        substr($serial_seed, 17, 3),
        substr($serial_seed, 20, 12),
    );

    my @properties = (
        { name => 'pdf:version',            value => ($audit->{pdf_version} // 'unknown') },
        { name => 'pdf:size_bytes',         value => '' . ($audit->{size_bytes} // 0) },
        { name => 'pdf:revision_count',     value => '' . ($audit->{incremental}{revision_count} // 0) },
        { name => 'pdf:pdfua_score',        value => '' . ($audit->{pdfua}{score} // 0) },
        { name => 'pdf:pdfua_candidate',    value => $audit->{pdfua}{is_pdfua_candidate} ? 'true' : 'false' },
        { name => 'pdf:linearized',         value => $audit->{is_linearized} ? 'true' : 'false' },
    );
    if (defined $audit->{metadata}{producer}) {
        push @properties, { name => 'pdf:producer', value => $audit->{metadata}{producer} };
    }
    if (defined $audit->{metadata}{creator}) {
        push @properties, { name => 'pdf:creator', value => $audit->{metadata}{creator} };
    }

    my @components = (
        {
            type       => 'file',
            'bom-ref'  => 'pdf-document-primary',
            name       => ($audit->{filename} // 'document.pdf'),
            version    => 'rev-' . ($audit->{incremental}{revision_count} // 1),
            hashes     => [
                { alg => 'SHA-256', content => ($audit->{sha256} // '') },
            ],
            properties => \@properties,
        }
    );

    my $enc = $audit->{security}{encryption} || {};
    if ($enc->{encrypted}) {
        push @components, {
            type             => 'cryptographic-asset',
            'bom-ref'        => 'pdf-crypto-handler',
            name             => $enc->{algorithm},
            cryptoProperties => {
                assetType => 'algorithm',
                algorithmProperties => {
                    primitive              => 'block-cipher',
                    parameterSetIdentifier => '' . ($enc->{key_bits} // 128),
                },
            },
        };
    }

    my $bom = {
        bomFormat    => 'CycloneDX',
        specVersion  => '1.6',
        serialNumber => "urn:uuid:$uuid",
        version      => 1,
        metadata     => {
            tools => [
                {
                    vendor  => 'Utilvo',
                    name    => 'PDF::ISO32000::Audit',
                    version => $VERSION,
                }
            ],
        },
        components   => \@components,
    };

    return JSON::PP->new->utf8->canonical->pretty->encode($bom);
}

1;

__END__

=encoding utf8

=head1 NAME

PDF::ISO32000::Audit::CycloneDX - Generate ECMA-424 CycloneDX v1.6 Document SBOM and CBOM manifests

=head1 SYNOPSIS

    use PDF::ISO32000::Audit;

    my $auditor  = PDF::ISO32000::Audit->new();
    my $cdx_json = $auditor->generate_cyclonedx_sbom($pdf_bytes, filename => 'report.pdf');

=head1 DESCRIPTION

Inspects ISO 32000 C</Encrypt> dictionaries (RC4-40, RC4-128, AES-128-CBC, AES-256-CBC)
and emits deterministic ECMA-424 CycloneDX v1.6 JSON documents with SHA-256 hashes and
C<cryptographic-asset> CBOM entries.

=cut
