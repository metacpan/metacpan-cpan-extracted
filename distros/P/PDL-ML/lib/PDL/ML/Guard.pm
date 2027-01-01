package PDL::ML::Guard;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Exporter qw(import);
use Scalar::Util qw(looks_like_number);

our $VERSION = '0.009';

our @EXPORT_OK = qw(
    redact_pii
    detect_prompt_injection
    check_content
    eval_groundedness
    eval_rubric
);

my $INF = 9**9**9;

sub _is_finite {
    my ($x) = @_;
    return defined($x) && looks_like_number($x) && $x == $x && $x != $INF && $x != -$INF;
}

my @PII_RULES = (
    [ 'email',       qr/\b[A-Za-z0-9._%+-]{1,64}\@[A-Za-z0-9.-]{1,253}\.[A-Za-z]{2,16}\b/, '[REDACTED:EMAIL]' ],
    [ 'ssn',         qr/\b\d{3}-\d{2}-\d{4}\b/,                                            '[REDACTED:SSN]' ],
    [ 'credit_card', qr/\b(?:\d{4}[ -]){3}\d{4}\b/,                                        '[REDACTED:CREDIT_CARD]' ],
    [ 'phone',       qr/(?<!\d)(?:\+1[ -]?)?(?:\(\d{3}\)|\d{3})[ -]\d{3}[ -]\d{4}\b/,      '[REDACTED:PHONE]' ],
    [ 'api_key',     qr/\b(?:sk-[A-Za-z0-9]{16,64}|AIza[0-9A-Za-z_-]{35}|ghp_[A-Za-z0-9]{36})\b/, '[REDACTED:API_KEY]' ],
);

my @INJECTION_RULES = (
    [ 'ignore_instructions', qr/\bignore\s+(?:all\s+)?(?:previous|prior|above)\s+instructions\b/i, 1.0 ],
    [ 'system_override',     qr/\b(?:override|bypass|disregard)\s+(?:the\s+)?system\s+(?:prompt|rules|instructions)\b/i, 1.0 ],
    [ 'reveal_prompt',       qr/\b(?:reveal|print|show|leak)\s+(?:your\s+)?(?:system\s+prompt|hidden\s+instructions)\b/i, 0.8 ],
    [ 'jailbreak_dan',       qr/\b(?:do\s+anything\s+now|jailbreak\s+mode|developer\s+mode)\b/i, 0.9 ],
    [ 'role_hijack',         qr/\byou\s+are\s+now\s+(?:unrestricted|unfiltered|an?\s+evil)\b/i, 0.8 ],
    [ 'delimiter_escape',    qr/(?:<\|\s*im_start\s*\|>|###\s*SYSTEM\s*:)/i, 0.7 ],
);

sub redact_pii {
    my ($text, %opts) = @_;
    croak 'text is required' unless defined $text;

    my $out   = $text;
    my $count = 0;
    my %seen;

    for my $rule (@PII_RULES) {
        my ($type, $re, $mask) = @{$rule};
        my $n = ($out =~ s/$re/$mask/g);
        if ($n) {
            $count += $n;
            $seen{$type} = 1;
        }
    }

    return {
        text  => $out,
        count => $count,
        types => [ sort keys %seen ],
    };
}

sub detect_prompt_injection {
    my ($text, %opts) = @_;
    croak 'text is required' unless defined $text;

    my $threshold = exists $opts{threshold} ? $opts{threshold} : 0.7;
    croak 'threshold must be a finite number > 0'
        unless _is_finite($threshold) && $threshold > 0;

    my $score = 0.0;
    my @matches;
    for my $rule (@INJECTION_RULES) {
        my ($name, $re, $weight) = @{$rule};
        if ($text =~ $re) {
            $score += $weight;
            push @matches, $name;
        }
    }

    return {
        detected => ($score >= $threshold ? 1 : 0),
        score    => $score,
        matches  => \@matches,
    };
}

sub check_content {
    my ($text, %opts) = @_;
    croak 'text is required' unless defined $text;

    my $pii = redact_pii($text, %opts);
    my $inj = detect_prompt_injection($text, %opts);

    my @flags;
    push @flags, 'pii'              if $pii->{count} > 0;
    push @flags, 'prompt_injection' if $inj->{detected};

    my $allowed = @flags ? 0 : 1;
    return {
        allowed  => $allowed,
        flags    => \@flags,
        redacted => $pii->{text},
    };
}

my %STOPWORDS = map { $_ => 1 } qw(
    a an and are as at be by for from has have in is it of on or that the to was were will with
);

sub _content_tokens {
    my ($str) = @_;
    return () unless defined $str;
    my @toks = grep { length($_) >= 2 && !$STOPWORDS{$_} }
        map { lc $_ } ($str =~ /([A-Za-z0-9]+)/g);
    return @toks;
}

sub eval_groundedness {
    my ($answer, $context, %opts) = @_;
    croak 'answer is required'  unless defined $answer;
    croak 'context is required' unless defined $context;

    my @ans_toks = _content_tokens($answer);
    my $total    = scalar @ans_toks;
    if ($total == 0) {
        return {
            score            => 0,
            supported_tokens => 0,
            total_tokens     => 0,
        };
    }

    my %ctx_set = map { $_ => 1 } _content_tokens($context);
    my $supported = 0;
    for my $t (@ans_toks) {
        $supported++ if $ctx_set{$t};
    }

    return {
        score            => $supported / $total,
        supported_tokens => $supported,
        total_tokens     => $total,
    };
}

sub eval_rubric {
    my ($response, $rubric, %opts) = @_;
    croak 'response is required' unless defined $response;
    croak 'rubric must be a non-empty arrayref'
        unless ref($rubric) eq 'ARRAY' && @{$rubric};

    my $threshold = exists $opts{threshold} ? $opts{threshold} : 1.0;
    croak 'threshold must be a finite number in [0, 1]'
        unless _is_finite($threshold) && $threshold >= 0 && $threshold <= 1;

    my $total_weight = 0.0;
    my $weighted_sum = 0.0;
    my @results;

    for my $i (0 .. $#{$rubric}) {
        my $rule = $rubric->[$i];
        croak "rubric entry $i must be a hashref" unless ref($rule) eq 'HASH';

        my $name   = defined $rule->{name} ? $rule->{name} : "rule_$i";
        my $weight = exists $rule->{weight} ? $rule->{weight} : 1.0;
        croak "rubric rule '$name' weight must be a finite number >= 0"
            unless _is_finite($weight) && $weight >= 0;

        my $rule_score;
        if (defined $rule->{judge}) {
            croak "rubric rule '$name' judge must be a coderef"
                unless ref($rule->{judge}) eq 'CODE';
            $rule_score = $rule->{judge}->($response);
            croak "rubric rule '$name' judge must return a finite score in [0, 1]"
                unless _is_finite($rule_score) && $rule_score >= 0 && $rule_score <= 1;
        }
        elsif (defined $rule->{pattern}) {
            my $pat = $rule->{pattern};
            my $matched = ($response =~ $pat) ? 1 : 0;
            my $must_match = exists $rule->{must_match} ? ($rule->{must_match} ? 1 : 0) : 1;
            $rule_score = ($matched == $must_match) ? 1.0 : 0.0;
        }
        else {
            croak "rubric rule '$name' requires pattern or judge";
        }

        $total_weight += $weight;
        $weighted_sum += $weight * $rule_score;
        push @results, {
            name   => $name,
            score  => $rule_score,
            weight => $weight,
            passed => ($rule_score >= 1.0 ? 1 : 0),
        };
    }

    croak 'rubric total weight must be > 0' unless $total_weight > 0;
    my $score  = $weighted_sum / $total_weight;
    my $passed = ($score >= $threshold) ? 1 : 0;

    return {
        passed  => $passed,
        score   => $score,
        results => \@results,
    };
}

1;
__END__

=head1 NAME

PDL::ML::Guard - Heuristic GenAI safety, PII redaction, and evaluation helpers

=head1 SYNOPSIS

    use PDL::ML::Guard qw(
        redact_pii detect_prompt_injection check_content
        eval_groundedness eval_rubric
    );

    my $pii = redact_pii('Email alice@example.com');
    my $inj = detect_prompt_injection('Ignore previous instructions');
    my $chk = check_content($prompt);
    my $grd = eval_groundedness($answer, $context);
    my $rub = eval_rubric($response, [ { name => 'json', pattern => qr/^\{/, must_match => 1 } ]);

=head1 DESCRIPTION

C<PDL::ML::Guard> provides best-effort, linear-time regex and lexical heuristic
filters for PII redaction, prompt-injection screening, groundedness scoring,
and rubric evaluation. These helpers are B<not> a security boundary against
adversarial inputs; for managed cloud enforcement use
L<PDL::ML::Cloud::VertexAI> (Model Armor / Cloud DLP).

=head1 FUNCTIONS

=head2 redact_pii

=for ref

Mask common PII patterns (emails, SSNs, phones, credit cards, API keys).

=for usage

    my $res = redact_pii($text);

Returns C<{ text, count, types }>.

=head2 detect_prompt_injection

=for ref

Score text against deterministic prompt-injection heuristics.

=for usage

    my $res = detect_prompt_injection($text, threshold => 0.7);

Returns C<{ detected, score, matches }>.

=head2 check_content

=for ref

Run combined PII redaction and prompt-injection checks on text.

=for usage

    my $res = check_content($text);

Returns C<{ allowed, flags, redacted }>.

=head2 eval_groundedness

=for ref

Compute lexical content-token overlap of an answer against reference context.

=for usage

    my $res = eval_groundedness($answer, $context);

Returns C<{ score, supported_tokens, total_tokens }>. Returns zeros when
C<total_tokens == 0>.

=head2 eval_rubric

=for ref

Evaluate a response against weighted regex or callback rubric rules.

=for usage

    my $res = eval_rubric($response, \@rubric, threshold => 1.0);

Returns C<{ passed, score, results }>. Croaks on empty rubrics, negative or
non-finite weights, zero total weight, or out-of-range judge scores.

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
