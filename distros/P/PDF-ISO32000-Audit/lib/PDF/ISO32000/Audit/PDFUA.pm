package PDF::ISO32000::Audit::PDFUA;

use 5.014;
use strict;
use warnings;

our $VERSION = '1.00';

sub audit_bytes {
    my ($class, $bytes) = @_;
    $bytes = '' unless defined $bytes;

    my $has_struct_tree_root = ($bytes =~ /\/StructTreeRoot\b/) ? 1 : 0;
    my $has_marked_true      = ($bytes =~ /\/MarkInfo\s*<<[^>]*\/Marked\s+true\b/s || $bytes =~ /\/Marked\s+true\b/) ? 1 : 0;
    my $has_suspects_true    = ($bytes =~ /\/Suspects\s+true\b/) ? 1 : 0;
    my $has_display_doc_title = ($bytes =~ /\/DisplayDocTitle\s+true\b/) ? 1 : 0;
    my $has_pdfua_xmp        = ($bytes =~ /<pdfuaid:part>\s*\d+\s*<\/pdfuaid:part>/i || $bytes =~ /pdfuaid:part=/i) ? 1 : 0;
    my $has_tabs_structure   = ($bytes =~ /\/Tabs\s*\/S\b/) ? 1 : 0;

    my $lang_tag;
    if ($bytes =~ /\/Lang\s*\(([^)]+)\)/) {
        $lang_tag = $1;
        $lang_tag =~ s/^\s+|\s+$//g;
    }
    my $valid_bcp47 = (defined $lang_tag && $lang_tag =~ /^[a-zA-Z]{2,3}(?:-[a-zA-Z0-9]{2,8})*$/) ? 1 : 0;

    my $has_title = 0;
    if ($bytes =~ /\/Title\s*\(([^)]+)\)/ && length($1) > 0) {
        $has_title = 1;
    }
    elsif ($bytes =~ /\/Title\s*<[0-9A-Fa-f]{4,}>/) {
        $has_title = 1;
    }
    elsif ($bytes =~ /<dc:title>.*?<rdf:li[^>]*>([^<]+)<\/rdf:li>/is && $1 =~ /\S/) {
        $has_title = 1;
    }

    my $figure_count = () = $bytes =~ /\/S\s*\/Figure\b|\/Figure\b/g;
    my $alt_count    = () = $bytes =~ /\/Alt\s*(?:\(|<)/g;

    my @checks = (
        {
            id       => 'MATTERHORN-01-001',
            clause   => 'ISO 14289-1 7.1',
            title    => 'Document is marked as Tagged PDF (/Marked true)',
            passed   => ($has_marked_true && !$has_suspects_true) ? 1 : 0,
            weight   => 25,
        },
        {
            id       => 'MATTERHORN-01-002',
            clause   => 'ISO 14289-1 7.1',
            title    => 'Logical Structure Tree Root (/StructTreeRoot) present',
            passed   => $has_struct_tree_root,
            weight   => 25,
        },
        {
            id       => 'MATTERHORN-11-001',
            clause   => 'ISO 14289-1 7.2',
            title    => 'Natural language declared in Catalog (/Lang BCP-47)',
            passed   => $valid_bcp47,
            weight   => 15,
        },
        {
            id       => 'MATTERHORN-07-001',
            clause   => 'ISO 14289-1 7.1',
            title    => 'Document metadata contains non-empty Title',
            passed   => $has_title,
            weight   => 10,
        },
        {
            id       => 'MATTERHORN-07-002',
            clause   => 'ISO 14289-1 7.1',
            title    => 'ViewerPreferences sets /DisplayDocTitle true',
            passed   => $has_display_doc_title,
            weight   => 10,
        },
        {
            id       => 'MATTERHORN-06-001',
            clause   => 'ISO 14289-1 5',
            title    => 'XMP metadata stream includes pdfuaid:part identifier',
            passed   => $has_pdfua_xmp,
            weight   => 10,
        },
        {
            id       => 'MATTERHORN-09-003',
            clause   => 'ISO 14289-1 7.18.3',
            title    => 'Page tabbing order follows structure (/Tabs /S)',
            passed   => $has_tabs_structure,
            weight   => 5,
        },
    );

    my $score = 0;
    for my $c (@checks) {
        $score += $c->{weight} if $c->{passed};
    }

    my $is_candidate = (
        $has_marked_true
        && !$has_suspects_true
        && $has_struct_tree_root
        && $valid_bcp47
        && $has_title
        && $has_display_doc_title
    ) ? 1 : 0;

    return {
        score               => $score,
        is_pdfua_candidate  => $is_candidate,
        has_struct_tree     => $has_struct_tree_root,
        marked_true         => $has_marked_true,
        suspects_true       => $has_suspects_true,
        lang                => $lang_tag,
        valid_bcp47_lang    => $valid_bcp47,
        has_title           => $has_title,
        display_doc_title   => $has_display_doc_title,
        pdfua_xmp_declared  => $has_pdfua_xmp,
        tabs_follow_struct  => $has_tabs_structure,
        figure_tag_mentions => $figure_count,
        alt_text_entries    => $alt_count,
        checks              => \@checks,
    };
}

1;

__END__

=encoding utf8

=head1 NAME

PDF::ISO32000::Audit::PDFUA - ISO 14289-1 (PDF/UA-1) and Matterhorn Protocol structural tag auditor

=head1 SYNOPSIS

    use PDF::ISO32000::Audit::PDFUA;

    my $res = PDF::ISO32000::Audit::PDFUA->audit_bytes($pdf_bytes);
    print "Score: $res->{score}/100\n";

=head1 DESCRIPTION

Evaluates machine-testable Matterhorn Protocol checkpoints on raw PDF byte streams,
including C</StructTreeRoot>, C</MarkInfo>, C</Lang> BCP-47 tags, C</DisplayDocTitle>,
C<pdfuaid:part> XMP declarations, and C</Tabs /S> annotation tabbing order.

=cut
