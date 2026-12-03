use 5.014;
use strict;
use warnings;
use Test::More;
use JSON::PP qw(decode_json);
use PDF::ISO32000::Audit;

my $accessible_pdf = join("\n",
    "%PDF-1.7",
    "%\xE2\xE3\xCF\xD3",
    "1 0 obj",
    "<< /Type /Catalog /Pages 2 0 R /Lang (en-US)",
    "   /MarkInfo << /Marked true >>",
    "   /StructTreeRoot 4 0 R",
    "   /ViewerPreferences << /DisplayDocTitle true >> >>",
    "endobj",
    "2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj",
    "3 0 obj << /Type /Page /Parent 2 0 R /Tabs /S >> endobj",
    "4 0 obj << /Type /StructTreeRoot >> endobj",
    "5 0 obj << /Title (Annual Accessibility Compliance Report) /Producer (Utilvo Engine) /Creator (Perl Test) >> endobj",
    "6 0 obj << /Type /Metadata /Subtype /XML >> stream",
    "<x:xmpmeta><rdf:RDF><rdf:Description><pdfuaid:part>1</pdfuaid:part></rdf:Description></rdf:RDF></x:xmpmeta>",
    "endstream endobj",
    "xref",
    "0 7",
    "0000000000 65535 f ",
    "trailer << /Size 7 /Root 1 0 R /Info 5 0 R >>",
    "startxref",
    "512",
    "%%EOF",
) . "\n";

my $auditor = PDF::ISO32000::Audit->new();
my $res = $auditor->inspect_bytes($accessible_pdf, filename => 'accessible.pdf');

ok($res->{valid_pdf}, 'Detects valid %PDF-1.7 header');
is($res->{pdf_version}, '1.7', 'Extracts exact PDF version 1.7');
is($res->{binary_comment_mark}, 1, 'Detects ISO 32000-1 4-byte high-bit binary marker');
is($res->{page_count_estimate}, 1, 'Counts /Type /Page leaf objects without matching /Type /Pages');
is($res->{metadata}{title}, 'Annual Accessibility Compliance Report', 'Extracts Info /Title');
is($res->{metadata}{producer}, 'Utilvo Engine', 'Extracts Info /Producer');

# PDF/UA-1 checks
is($res->{pdfua}{score}, 100, 'Full PDF/UA-1 compliant stream achieves 100/100 score');
is($res->{pdfua}{is_pdfua_candidate}, 1, 'Marked as valid PDF/UA-1 candidate');
is($res->{pdfua}{lang}, 'en-US', 'Extracts BCP-47 language tag');

# Incremental updates & rollback test
my $incremental_pdf = $accessible_pdf . join("\n",
    "7 0 obj << /Type /Annot /Subtype /Link /URI (https://example.org) /OpenAction << /S /JavaScript /JS (app.alert(1)) >> >> endobj",
    "xref",
    "7 1",
    "0000000700 00000 n ",
    "trailer << /Size 8 /Root 1 0 R /Prev 512 /Encrypt << /Filter /Standard /V 5 /R 6 /CFM /AESV3 /Length 256 >> >>",
    "startxref",
    "820",
    "%%EOF",
) . "\n";

my $inc_res = $auditor->inspect_bytes($incremental_pdf, filename => 'incremental.pdf');
is($inc_res->{incremental}{revision_count}, 2, 'Detects 2 %%EOF revisions');
is($inc_res->{incremental}{has_incremental_updates}, 1, 'Flags incremental updates');
is($inc_res->{security}{encryption}{algorithm}, 'AES-256-CBC', 'Detects ISO 32000-2 V=5 AES-256-CBC encryption');
ok((grep { $_ eq 'JavaScript' } @{ $inc_res->{security}{active_content} }), 'Flags embedded JavaScript vector');

my $sanitized = $auditor->sanitize_incremental($incremental_pdf);
is($sanitized, $accessible_pdf, 'strip_incremental_updates restores exact baseline PDF byte-for-byte');

# CycloneDX v1.6 SBOM/CBOM test
my $cdx_raw = $auditor->generate_cyclonedx_sbom($incremental_pdf, filename => 'incremental.pdf');
my $cdx = decode_json($cdx_raw);
is($cdx->{bomFormat}, 'CycloneDX', 'Emits valid CycloneDX bomFormat');
is($cdx->{specVersion}, '1.6', 'Emits ECMA-424 CycloneDX specVersion 1.6');
is(scalar(@{ $cdx->{components} }), 2, 'Includes both file component and cryptographic-asset CBOM entry');
is($cdx->{components}[1]{name}, 'AES-256-CBC', 'CBOM records AES-256-CBC cipher');

done_testing();
