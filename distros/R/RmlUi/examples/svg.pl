use strict;
use warnings;
use RmlUi::Application;

my $app = RmlUi::Application->new(
    title => 'SVG example', width => 320, height => 200,
);
my $doc = $app->load_document_from_string(<<'RML');
<rml>
<head><style>
body { background-color: #20242b; color: white; padding: 20px; }
svg { display: block; width: 80px; height: 80px; margin-bottom: 12px; }
</style></head>
<body>
<svg width="80" height="80" viewBox="0 0 80 80">
    <rect x="4" y="4" width="72" height="72" rx="12" fill="#3e8bce"/>
    <path d="M18 40 L34 56 L62 24" fill="none" stroke="white" stroke-width="6"/>
</svg>
<div>Native SVG rendering with RmlUi</div>
</body>
</rml>
RML
$doc->show;
$app->run;
