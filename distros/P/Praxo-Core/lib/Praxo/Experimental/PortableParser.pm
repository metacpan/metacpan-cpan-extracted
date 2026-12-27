package Praxo::Experimental::PortableConfig;

use strict;
use warnings;

sub _scan {
    my ($text) = @_;
    my @stack;
    my $index = 0;
    my $length = length($text);
    my $finished = 0;
    while ($index < $length) {
        my $character = substr($text, $index, 1);
        if ($finished) {
            return 'trailing' unless $character =~ /\s/;
            $index++;
            next;
        }
        if ($character eq '"') {
            my $start = $index;
            my $finish = $index + 1;
            while ($finish < $length) {
                my $current = substr($text, $finish, 1);
                if ($current eq '\\') { $finish += 2; next; }
                last if $current eq '"';
                $finish++;
            }
            return 'ok' if $finish >= $length;
            my $raw = substr($text, $start, $finish - $start + 1);
            my $decoded = eval { JSON::PP->new->allow_nonref->decode($raw) };
            return 'ok' if $@ || ref($decoded);
            $index = $finish + 1;
            if (@stack) {
                my $top = $stack[-1];
                if ($top->{object} && $top->{expect}) {
                    my $lookahead = $index;
                    $lookahead++ while $lookahead < $length && substr($text, $lookahead, 1) =~ /\s/;
                    if ($lookahead < $length && substr($text, $lookahead, 1) eq ':') {
                        return 'duplicate' if $top->{keys}{$decoded};
                        $top->{keys}{$decoded} = 1;
                        $top->{expect} = 0;
                    }
                }
            }
            next;
        }
        if ($character eq '{') {
            push @stack, { object => 1, keys => {}, expect => 1 };
        } elsif ($character eq '[') {
            push @stack, { object => 0, keys => {}, expect => 0 };
        } elsif ($character eq '}' || $character eq ']') {
            pop @stack;
            $finished = 1 unless @stack;
        } elsif ($character eq ',') {
            $stack[-1]{expect} = 1 if @stack && $stack[-1]{object};
        }
        $index++;
    }
    return 'ok';
}

sub _parse {
    my ($data) = @_;
    my $text;
    eval { $text = Encode::decode('UTF-8', $data, Encode::FB_CROAK); 1 }
        or die _error(_diag('parse', 'CONFIG_JSON_INVALID_UTF8', [], 'input is not valid UTF-8'));
    die _error(_diag('parse', 'CONFIG_JSON_TOO_LARGE', [], 'configuration exceeds the input limit'))
        if length(Encode::encode('UTF-8', $text)) > (1 << 20);
    my $status = _scan($text);
    die _error(_diag('parse', 'CONFIG_JSON_DUPLICATE_KEY', [], 'duplicate JSON object key'))
        if $status eq 'duplicate';
    die _error(_diag('parse', 'CONFIG_JSON_TRAILING', [], 'trailing data after the JSON object'))
        if $status eq 'trailing';
    my $document = eval { JSON::PP->new->allow_nonref->max_depth(64)->decode($text) };
    if ($@) {
        my $code = $@ =~ /depth/i ? 'CONFIG_JSON_TOO_DEEP' : 'CONFIG_JSON_INVALID';
        die _error(_diag('parse', $code, [], 'configuration is not valid JSON'));
    }
    die _error(_diag('parse', 'CONFIG_JSON_NOT_OBJECT', [], 'configuration must be a JSON object'))
        unless ref($document) eq 'HASH';
    die _error(_diag('parse', 'CONFIG_JSON_INVALID', [], 'non-finite numbers are not supported'))
        if _has_nonfinite($document);
    return $document;
}

1;
