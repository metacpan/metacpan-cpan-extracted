#!/usr/bin/env perl
# CSS easing: envelopes as linear() timing functions in a web page
# Shows to_css()
#
# Usage:
#   perl eg/122-css-easing.pl > easing.html
use strict;
use warnings;
use Math::SegmentedEnvelope qw(env);

my @easings = (
    ['bounce out'  => env([[0, 1], [1], [1]], morpher_formula => 'bounce_out')],
    ['elastic out' => env([[0, 1], [1], [1]], morpher_formula => 'elastic_out')],
    ['two steps'   => env([[0, 0.5, 0.5, 1], [0.3, 0.4, 0.3], [1, 1, 1]], morpher_formula => 'smoothstep')],
    ['wind up'     => env([[0, -0.15, 1.05, 1], [0.25, 0.5, 0.25], [-2, 3, -2]])],
);

my ($rules, $rows) = ('', '');
for my $i (0 .. $#easings) {
    my ($name, $envelope) = @{$easings[$i]};
    my $css = $envelope->to_css(tolerance => 0.003);
    $rules .= "#e$i { animation-timing-function: $css; }\n";
    $rows  .= qq{<p>$name</p><div class="track"><div class="ball" id="e$i"></div></div>\n};
    warn sprintf "%-12s %3d stops\n", $name, scalar(() = $css =~ /%/g);
}

print <<"HTML";
<!DOCTYPE html>
<html lang="en">
<meta charset="utf-8">
<title>Envelope easing</title>
<style>
body { font: 16px sans-serif; max-width: 40em; margin: 2em auto; padding: 0 3em; }
.track { border-bottom: 1px solid #999; }
.ball { width: 100%; animation: move 2s infinite alternate; }
.ball::before { content: ""; display: block; width: 2em; height: 2em; border-radius: 50%; background: #c43; }
\@keyframes move { from { transform: translateX(0); } to { transform: translateX(calc(100% - 2em)); } }
$rules</style>
$rows</html>
HTML
