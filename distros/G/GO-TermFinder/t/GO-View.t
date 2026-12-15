use strict;
use warnings;
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;
use GD;
use GO::AnnotationProvider::AnnotationParser;
use GO::OntologyProvider::OboParser;
use GO::TermFinder;
use GO::View;

plan skip_all => 'Graphviz dot is required' unless grep {
    -x File::Spec->catfile($_, $^O eq 'MSWin32' ? 'dot.exe' : 'dot')
} File::Spec->path;

my $directory = tempdir(CLEANUP => 1);
my $obo = File::Spec->catfile($directory, 'test.obo');
open my $fixture, '>', $obo or die "Cannot write $obo: $!";
print {$fixture} <<'OBO';
format-version: 1.2

[Term]
id: GO:0008150
name: biological_process
namespace: biological_process

[Term]
id: GO:9000001
name: test process with decimal layout coordinates
namespace: biological_process
is_a: GO:0008150

[Term]
id: GO:9000002
name: child of the test process
namespace: biological_process
alt_id: GO:9000003
is_a: GO:9000001
OBO
close $fixture or die "Cannot close $obo: $!";

my $ontology = GO::OntologyProvider::OboParser->new(ontologyFile => $obo, aspect => 'P');
my $view = GO::View->new(
    -ontologyProvider => $ontology,
    -goid => 'GO:0008150',
    -configFile => File::Spec->catfile('examples', 'GoView.conf'),
    -imageDir => $directory,
    -imageName => 'custom',
    -nodeUrl => 'https://example.invalid/<REPLACE_THIS>',
);
ok($view->graph, 'Ontology-only view creates a graph');
is($view->showGraph, $view->imageFile, 'Rendering returns the requested image path');
ok(-s $view->imageFile, 'Requested image exists and is nonempty');
like($view->imageMap // '', qr{custom.(?:png|gif)}, 'Image map points to the requested image');
like($view->imageMap // '', qr{example.invalid/GO:\d+}i, 'Image map contains a GO node link');

my $image_only = GO::View->new(
    -ontologyProvider => $ontology,
    -goid => 'GO:0008150',
    -configFile => File::Spec->catfile('examples', 'GoView.conf'),
    -imageDir => $directory,
    -imageName => 'image-only',
    -nodeUrl => 'https://example.invalid/<REPLACE_THIS>',
);
is($image_only->createImage, $image_only->imageFile, 'Image-only path returns the requested image');
ok(-s $image_only->imageFile, 'Image-only output exists and is nonempty');

$image_only->showGraph;
like($image_only->imageMap // '', qr{example[.]invalid/GO:[0-9]+}i,
    'Image-only mode does not prevent a later image map');

my $empty = GO::View->new(
    -ontologyProvider => $ontology,
    -goid => 'GO:0008150',
    -configFile => File::Spec->catfile('examples', 'GoView.conf'),
    -imageDir => $directory,
    -annotationProvider => bless({}, 'UnusedAnnotationProvider'),
    -termFinder => [],
    -aspect => 'P',
);
ok(!$empty->graph, 'Enrichment view with no passing terms has no graph');
ok(!defined scalar $empty->createImage, 'Image-only mode returns no image for empty results');
is($empty->showGraph, $empty->imageFile, 'Empty graph preserves the configured output path');
ok(!-e $empty->imageFile, 'Empty results write no image');
ok(!defined $empty->imageMap, 'Empty results have no image map');


my $zero_cutoff = GO::View->new(
    -ontologyProvider => $ontology,
    -goid => 'GO:0008150',
    -configFile => File::Spec->catfile('examples', 'GoView.conf'),
    -imageDir => $directory,
    -annotationProvider => bless({}, 'UnusedAnnotationProvider'),
    -termFinder => [{
        NODE => $ontology->nodeFromId('GO:9000001'),
        CORRECTED_PVALUE => 0.005,
        ANNOTATED_GENES => {},
    }],
    -aspect => 'P',
    -pvalueCutOff => 0,
);
ok(!$zero_cutoff->graph, 'A positive p-value does not pass a zero view cutoff');

my %view_args = (
    -ontologyProvider => $ontology,
    -configFile => File::Spec->catfile('examples', 'GoView.conf'),
    -imageDir => $directory,
    -nodeUrl => 'https://example.invalid/<REPLACE_THIS>',
);

{
    no warnings qw(redefine once);
    my $can = GD::Image->can('can');
    local *GD::Image::can = sub {
        my ($invocant, $method) = @_;
        return sub { die 'The Graphviz fallback should encode the PNG' } if $method eq 'png';
        return $can->($invocant, $method);
    };
    local *GraphViz::as_text = sub { return "digraph test {}\n" };
    my $view = GO::View->new(%view_args, -goid => 'GO:0008150', -imageName => 'png-fallback');
    is($view->createImage, $view->imageFile, 'Fallback honors the requested path');
    like($view->imageFile, qr/\.png\z/, 'The fallback uses the selected PNG filename');
    open my $image, '<:raw', $view->imageFile or die "Cannot read PNG: $!";
    my $header = '';
    read($image, $header, 8);
    is($header, "\x89PNG\r\n\x1a\n", 'The fallback writes a PNG signature');
}

subtest 'Blank Graphviz directory settings leave the environment alone' => sub {
    local $ENV{PATH} = $ENV{PATH};
    local $ENV{LD_LIBRARY_PATH};
    delete $ENV{LD_LIBRARY_PATH};
    my $path = $ENV{PATH};
    GO::View->new(%view_args, -goid => 'GO:0008150');
    is($ENV{PATH}, $path, 'Blank binDir leaves PATH alone');
    ok(!exists $ENV{LD_LIBRARY_PATH}, 'Blank libDir leaves LD_LIBRARY_PATH unset');
};

subtest 'Constructor validation and automatic image naming' => sub {
    for my $key (qw(-ontologyProvider -configFile -imageDir)) {
        my %incomplete = %view_args;
        delete $incomplete{$key};
        eval { GO::View->new(%incomplete) };
        like($@, qr/Can't build .* without the ontologyProvider/, "Missing $key is diagnosed");
    }
    eval { GO::View->new(%view_args, -goid => 'not-a-go-id') };
    like($@, qr/GO:0000166/, 'Invalid GO ID reports the accepted format');
    eval { GO::View->new(%view_args, -goid => 'GO:0008150', -aspect => 'P') };
    like($@, qr/pass annotation provider and term finder/, 'Incomplete enrichment arguments are rejected');
    my $missing_config = File::Spec->catfile($directory, 'missing.conf');
    eval { GO::View->new(%view_args, -goid => 'GO:0008150', -configFile => $missing_config) };
    like($@, qr/Can't open '\Q$missing_config\E' for reading/, 'Unreadable config reports the path');

    my %options = (%view_args, -goid => '8150', -imageDir => "$directory/",
        -imageUrlRoot => 'https://example.invalid/images');
    my $first = GO::View->new(%options);
    ok(-s $first->showGraph, 'A numeric GO ID renders a graph');
    my $second = GO::View->new(%options);
    isnt($second->imageFile, $first->imageFile, 'Automatic names avoid an existing image');
    ok(-s $second->showGraph, 'The second image renders');
    my (undef, undef, $filename) = File::Spec->splitpath($second->imageFile);
    like($second->imageMap // '', qr{https://example[.]invalid/images/\Q$filename\E},
        'The image map joins the URL root and actual image name');
};

subtest 'View options diagnose incomplete enrichment and unwritable output' => sub {
    my %enrichment = (-annotationProvider => bless({}, 'UnusedAnnotationProvider'),
        -termFinder => [], -aspect => 'P');
    for my $key (sort keys %enrichment) {
        my %incomplete = %enrichment;
        delete $incomplete{$key};
        eval { GO::View->new(%view_args, -goid => '8150', %incomplete) };
        like($@, qr/pass annotation provider and term finder/, "Enrichment requires $key");
    }

    for my $name (undef, '') {
        my $automatic = GO::View->new(%view_args, -goid => '8150', -imageName => $name);
        like($automatic->imageFile, qr{GOview\.\d+\.(?:png|gif)\z}, 'An empty optional name uses the automatic path');
    }

    my $absent_directory = File::Spec->catdir($directory, 'absent');
    for my $postscript (0, 1) {
        my $config = File::Spec->catfile($directory, "output-mode-$postscript.conf");
        open my $settings, '>', $config or die "Cannot write $config: $!";
        open my $defaults, '<', $view_args{-configFile} or die "Cannot read view config: $!";
        while (my $line = <$defaults>) {
            next if $line =~ /^makePs\b/i;
            print {$settings} $line;
        }
        close $defaults or die "Cannot close view config: $!";
        print {$settings} "\nmakePs = $postscript\n";
        close $settings or die "Cannot close $config: $!";
        my $view = GO::View->new(%view_args, -goid => '8150', -configFile => $config,
            -imageDir => $absent_directory, -imageName => 'missing-output');
        my $path = $view->imageFile;
        $path =~ s/\.[^.]+\z/.ps/ if $postscript;
        eval { $view->showGraph };
        like($@, qr/Cannot create \Q$path\E/, 'The renderer identifies the unwritable output path');
    }
};

subtest 'GIF rendering when GD has no PNG support' => sub {
    plan skip_all => 'GD GIF encoding is required' unless GD::Image->can('gif');
    my $can = GD::Image->can('can');
    no warnings qw(redefine once);
    local *GD::Image::can = sub {
        my ($invocant, $method) = @_;
        return undef if $method eq 'png';
        return $can->($invocant, $method);
    };
    for my $fallback (0, 1) {
        my $view = GO::View->new(%view_args, -goid => 'GO:0008150', -imageName => "gif-$fallback");
        like($view->imageFile, qr/\.gif\z/, 'The renderer chooses a GIF filename');
        if ($fallback) {
            local *GraphViz::as_text = sub { "digraph test {}\n" };
            my $fixture = GD::Image->new(1, 1);
            $fixture->colorAllocate(255, 255, 255);
            my $gif = $fixture->gif;
            my $calls = 0;
            {
                local *GraphViz::as_gif = sub { ++$calls; return $gif };
                is($view->createImage, $view->imageFile, 'Graphviz fallback returns the GIF path');
                is($calls, 1, 'The fallback requests GIF output from Graphviz');
            }
        } else {
            $view->showGraph;
            like($view->imageMap // '', qr/gif-0\.gif/, 'The image map names the rendered GIF');
        }
        open my $image, '<:raw', $view->imageFile or die "Cannot read GIF: $!";
        my $header = '';
        read($image, $header, 6);
        like($header, qr/\AGIF8[79]a\z/, "The selected renderer writes a GIF header (fallback=$fallback)");
        ok(GD::Image->new($view->imageFile), 'GD can decode the rendered GIF');
    }
};

subtest 'Graphviz fallback reports missing renderer output' => sub {
    my $view = GO::View->new(%view_args, -goid => 'GO:0008150',
        -imageName => 'missing-renderer-output');
    no warnings qw(redefine once);
    local *GraphViz::as_text = sub { "digraph test {}\n" };
    local *GraphViz::as_png = sub { '' };
    local *GraphViz::as_gif = sub { '' };
    eval { $view->createImage };
    like($@, qr/Graphviz produced no (?:GIF|PNG) output/, 'Missing output raises a rendering error');
    ok(!-e $view->imageFile, 'The failed render creates no image file');
};

subtest 'Rendering without link URLs produces an image without a map' => sub {
    my $view = GO::View->new(%view_args, -goid => 'GO:0008150',
        -nodeUrl => undef, -imageName => 'no-links');
    ok(-s $view->showGraph, 'A graph without link URLs still renders');
    ok(!defined $view->imageMap, 'The renderer omits an empty image map');
};

subtest 'Ontology-only GO IDs have a single prefix' => sub {
    my $down = GO::View->new(%view_args, -goid => '8150');
    my $up = GO::View->new(%view_args, -goid => 'GO:9000002', -treeType => 'up');
    for my $case ([$down, '0008150'], [$up, '9000002']) {
        my ($view, $id) = @{$case};
        my $dot = $view->graph->as_text;
        like($dot, qr/\\nGO:\Q$id\E"/, "The graph label contains canonical GO:$id");
        unlike($dot, qr/GO:GO:/, 'No node label duplicates the GO prefix');
    }
};

subtest 'A constrained ancestor view keeps the path to the selected term' => sub {
    my $config = File::Spec->catfile($directory, 'node-limit.conf');
    open my $output, '>', $config or die "Cannot write $config: $!";
    print {$output} "maxNode = 1\n";
    close $output or die "Cannot close $config: $!";

    my $ancestors = GO::View->new(%view_args, -configFile => $config,
        -goid => 'GO:9000002', -treeType => 'up');
    my $dot = $ancestors->graph->as_text;
    unlike($dot, qr/GO:0008150/, 'The graph starts at the nearest shared ancestor');
    like($dot, qr/GO:9000001/, 'The immediate parent remains in the path');
    like($dot, qr/GO:9000002/, 'The selected leaf remains in the path');
    my @edges = $dot =~ /node\d+\s*->\s*node\d+/g;
    is(scalar @edges, 1, 'The ancestor path links the leaf to its parent');
};

subtest 'Configured term label width' => sub {
    my $config = File::Spec->catfile($directory, 'label-width.conf');
    open my $source, '<', $view_args{-configFile} or die "Cannot read view config: $!";
    open my $output, '>', $config or die "Cannot write $config: $!";
    print {$output} $_ while <$source>;
    print {$output} "\nmaxNodeNameWidth = 80\n";
    close $output or die "Cannot close $config: $!";

    my $graph = GO::View->new(%view_args, -goid => 'GO:0008150', -configFile => $config)->graph;
    like($graph->as_text, qr/test process with decimal layout coordinates/,
        'A wider label keeps the term together and preserves the descendant graph');
};

subtest 'Recorded DOT layout variants from the old compatibility fixes' => sub {
    my $layout = GO::View->new(%view_args, -goid => 'GO:0008150', -imageName => 'recorded-layout');
    my (@edge_positions, @drawn_labels);
    my $draw_edge = \&GO::View::_drawEdge;
    my $draw_name = \&GO::View::GD::drawName;
    {
        no warnings qw(redefine once);
        local *GO::View::_drawEdge = sub {
            push @edge_positions, $_[-1];
            return $draw_edge->(@_);
        };
        local *GO::View::GD::drawName = sub {
            my ($gd, %args) = @_;
            push @drawn_labels, $args{name};
            return $draw_name->($gd, %args);
        };
        # Keep decimal coordinates away from integer pixel boundaries.
        local *GraphViz::as_text = sub { return <<'DOT' };
digraph test {
    graph [bb="0,0,164.25,180.75",
        ratio=fill];
    node1 [height=0.5,
        label="biological_process\nGO:0008150",
        pos="82.125,148.5",
        width=1.75];
    node2 [width="2.25",
        label="Test process with wrapped \
coordinates\nGO:9000001",
        pos="82.125,63.5",
        height="0.5"];
    node3 [label="Incomplete node\nGO:9000002", width=1.75, height=0.5];
    node4 [pos="20,20", width=1.75, height=0.5];
    node5 [label="Missing y coordinate\nGO:1234567", pos="20", width=1.75, height=0.5];
    node6 [label="Missing width\nGO:9999996", pos="30,30", height=0.5];
    node7 [label="Missing height\nGO:9999997", pos="30,30", width=1.75];
    node8 [label="Unknown term\nGO:9999998", pos="120,100", width=1.75, height=0.5];
    node9 [label="\n\nGENE_WITH_BLANK_LINES", pos="80,30", width=1.75, height=0.5];
    node2 -> node3 [weight=1];
    node1 -> node2 [pos="e,82.125,75.5 82.125,132.25 82.125,110.5
        82.125,90.75 82.125,75.5"];
}
DOT
        $layout->showGraph;
    }
    my $image = GD::Image->new($layout->imageFile);
    ok($image, 'The recorded layout produces a decodable image');
    my $map = $layout->imageMap // '';
    is_deeply($image ? [$image->getBounds] : undef, [350, 259],
        'The recorded layout has the expected canvas size');
    for my $term (['GO:0008150', '38,37,143,63'], ['GO:9000001', '23,105,158,131']) {
        my ($goid, $expected) = @{$term};
        my ($rectangle) = $map =~ m{COORDS='([0-9,]+)' HREF='https://example[.]invalid/\Q$goid\E'};
        is($rectangle, $expected, "The recorded layout preserves the link rectangle for $goid");
    }
    unlike($map, qr{https://example[.]invalid/GO:9000002},
        'A labeled node without a position creates no link rectangle');
    unlike($map, qr{https://example[.]invalid/GO:1234567},
        'A node position missing its y coordinate creates no link');
    unlike($map, qr{https://example[.]invalid/GO:999999[678]},
        'Incomplete dimensions and unknown terms do not produce ontology links');
    ok(!grep(/^Missing (?:width|height)$/, @drawn_labels),
        'Nodes without dimensions do not draw text');
    ok(grep(/^GENE_WITH_BLANK_LINES$/, @drawn_labels), 'A label with blank lines still draws its text');
    ok(grep(/^Unknown term$/, @drawn_labels), 'The unknown term is drawn without a link');
    is(scalar @edge_positions, 1, 'Only the edge with routing coordinates is drawn');
    like($edge_positions[0] // '', qr/82[.]125,110[.]5\s+82[.]125,90[.]75/,
        'The renderer receives the coordinates on both lines of the wrapped edge');
};

subtest 'The synthetic ontology root has no ancestor graph' => sub {
    my $root = GO::View->new(%view_args, -goid => 'GO:0003673',
        -treeType => 'up', -imageName => 'synthetic-root');
    ok(!$root->graph, 'A root with no ancestor paths does not produce a graph');
    ok(!defined scalar $root->createImage, 'There is no ancestor image to create');
    ok(!-e $root->imageFile, 'No empty image is written');
};

subtest 'A leaf selected in descendant mode shows its parent path' => sub {
    my $leaf = GO::View->new(%view_args, -goid => 'GO:9000002',
        -treeType => 'down', -imageName => 'leaf-default');
    my $dot = $leaf->graph->as_text;
    like($dot, qr/\\nGO:9000002"/, 'The graph contains the selected leaf');
    like($dot, qr/\\nGO:9000001"/, 'The graph includes its parent');
    like($dot, qr/\bnode\d+\s*->\s*node\d+\b/, 'The graph connects the terms');
    ok(-s $leaf->showGraph, 'The implicit ancestor view renders an image');
    like($leaf->imageMap // '', qr{https://example[.]invalid/GO:9000001},
        'The parent term has a link in the implicit ancestor view');
};

subtest 'Ancestor tree with PostScript output' => sub {
    my $config = File::Spec->catfile($directory, 'postscript.conf');
    open my $default, '<', $view_args{-configFile} or die "Cannot read config: $!";
    my $settings = do { local $/; <$default> };
    close $default or die "Cannot close config: $!";
    $settings =~ s/^makePs\s*=\s*0$/makePs = 1/m or die 'Missing makePs setting';
    open my $output, '>', $config or die "Cannot write $config: $!";
    print {$output} $settings;
    close $output or die "Cannot close $config: $!";

    my $ancestor_view = GO::View->new(%view_args, -configFile => $config, -goid => 'GO:9000002',
        -treeType => 'up', -imageName => 'ancestors');
    ok($ancestor_view->graph, 'Ancestor mode creates a GraphViz graph');
    if ($ancestor_view->graph) {
        like($ancestor_view->graph->as_text, qr/node\d+\s*->\s*node\d+/, 'Ancestor graph contains a directed edge');
    }
    $ancestor_view->showGraph;
    like($ancestor_view->imageMap // '', qr{https://example[.]invalid/GO:9000001},
        'Ancestor image links to the immediate parent term');
    my $ps = File::Spec->catfile($directory, 'ancestors.ps');
    if (open my $postscript, '<', $ps) {
        like(scalar <$postscript>, qr/^%!PS/, 'PostScript output has a valid header');
        close $postscript or die "Cannot close $ps: $!";
    } else {
        fail('PostScript output was written');
    }
    ok(-s $ancestor_view->imageFile, 'PostScript mode also creates the raster image');

    my $failed_view = GO::View->new(%view_args, -configFile => $config, -goid => 'GO:9000002',
        -treeType => 'up', -imageName => 'missing-postscript');
    {
        no warnings qw(redefine once);
        local *GraphViz::as_ps = sub { '' };
        eval { $failed_view->showGraph };
        like($@, qr/Graphviz produced no PostScript output/, 'Missing PostScript output raises an error');
    }
    ok(!-e File::Spec->catfile($directory, 'missing-postscript.ps'),
        'A failed PostScript render creates no empty file');
};

sub check_enrichment_image {
    my ($image_name, $annotation_ids, $primary_only) = @_;
    my $gaf = File::Spec->catfile($directory, "$image_name.gaf");
    open my $annotations, '>', $gaf or die "Cannot write $gaf: $!";
    for my $gene (qw(GENE_A GENE_B GENE_C GENE_D)) {
        my @terms = $gene =~ /[AB]$/ ? @{$annotation_ids} : ('GO:0008150');
        for my $term (@terms) {
            print {$annotations} join("\t", 'TEST', $gene, $gene, '', $term, 'PMID:1', 'TAS', '',
                'P', '', '', 'gene', 'taxon:4932', '20261202', 'TEST'), "\n";
        }
    }
    close $annotations or die "Cannot close $gaf: $!";
    my $provider = GO::AnnotationProvider::AnnotationParser->new(annotationFile => $gaf);
    my $finder = GO::TermFinder->new(ontologyProvider => $ontology, annotationProvider => $provider, aspect => 'P');
    my @terms = $finder->findTerms(genes => [qw(GENE_A GENE_B)], correction => 'bonferroni');
    @terms = grep { $_->{NODE}->goid eq 'GO:9000002' } @terms if $primary_only;
    is(scalar @terms, 1, 'The selected primary-term result is present') if $primary_only;
    my $enriched = GO::View->new(%view_args, -goid => 'GO:0008150', -imageName => $image_name,
        -annotationProvider => $provider, -termFinder => \@terms, -aspect => 'P',
        -geneUrl => 'https://example.invalid/gene/<REPLACE_THIS>',
        -pvalueCutOff => $terms[0]{CORRECTED_PVALUE});
    ok($enriched->graph, 'A result equal to the cutoff produces an enrichment graph');
    $enriched->showGraph;
    my $map = $enriched->imageMap // '';
    like($map, qr{https://example[.]invalid/GO:9000002}, 'The enriched GO term has a link');
    like($map, qr{https://example[.]invalid/gene/GENE_A}, 'First query gene has a link');
    like($map, qr{https://example[.]invalid/gene/GENE_B}, 'Second query gene has a link');
    unlike($map, qr{https://example[.]invalid/gene/GENE_[CD]}, 'Background-only genes have no links');
    unlike($map, qr{https://example[.]invalid/GO:9000003}, 'The alternative GO ID is not used as a link');
    like($map, qr{\Q$image_name\E[.](?:gif|png)}, 'Enrichment image map names the rendered image');
    if (@{$annotation_ids} > 1) {
        for my $gene (qw(GENE_A GENE_B)) {
            my @links = $map =~ m{href=["']https://example[.]invalid/gene/\Q$gene\E["']}gi;
            is(scalar @links, 1, "Primary and alternative IDs produce one link for $gene");
        }
    }
}

subtest 'Enrichment image with gene and term links' => sub {
    check_enrichment_image('enrichment', ['GO:9000002'], 0);
};
subtest 'A primary-term graph includes alternative-only annotations' => sub {
    check_enrichment_image('alternative-enrichment', ['GO:9000003'], 1);
};
subtest 'A primary-term graph deduplicates primary and alternative annotations' => sub {
    check_enrichment_image('mixed-enrichment', [qw(GO:9000002 GO:9000003)], 1);
};

subtest 'Enrichment color bands and filtered annotations' => sub {
    my $gaf = File::Spec->catfile($directory, 'color-bands.gaf');
    open my $output, '>', $gaf or die "Cannot write $gaf: $!";
    for my $record (['QUERY', 'GO:9000002'], ['QUERY', 'GO:0008150'],
        ['QUERY', 'GO:9999999'], ['ROOT_ONLY', 'GO:0008150']) {
        my ($gene, $goid) = @{$record};
        print {$output} join("\t", 'TEST', $gene, $gene, '', $goid, 'PMID:1', 'TAS', '',
            'P', '', '', 'gene', 'taxon:4932', '20261202', 'TEST'), "\n";
    }
    close $output or die "Cannot close $gaf: $!";
    my $provider = GO::AnnotationProvider::AnnotationParser->new(annotationFile => $gaf);

    for my $band (
        [0, 'orange', [255, 175, 0]], [1e-10, 'orange', [255, 175, 0]],
        [1e-8, 'yellow', [255, 255, 0]], [1e-6, 'green', [0, 255, 51]],
        [1e-4, 'cyan', [127, 255, 255]], [1e-2, 'royalblue1', [80, 153, 255]],
        [0.02, 'burlywood2', [235, 199, 158]],
    ) {
        my ($pvalue, $color, $rgb) = @{$band};
        my @results = (
            { NODE => $ontology->nodeFromId('GO:9000002'), CORRECTED_PVALUE => $pvalue,
                ANNOTATED_GENES => { QUERY => 'QUERY' } },
            { NODE => $ontology->nodeFromId('GO:0008150'), CORRECTED_PVALUE => 0.03,
                ANNOTATED_GENES => { ROOT_ONLY => 'ROOT_ONLY' } },
        );
        my $view = GO::View->new(%view_args, -annotationProvider => $provider,
            -termFinder => \@results, -aspect => 'P', -pvalueCutOff => 0.05,
            -maxTopNodeToShow => 1, -imageName => "band-$color-$pvalue",
            -imageUrlRoot => 'https://example.invalid/images/');
        if ($pvalue == 0) {
            my $selected = GO::View->new(%view_args, -goid => 'GO:9000002',
                -annotationProvider => $provider, -termFinder => [$results[0]],
                -aspect => 'P', -imageName => 'enriched-top-term', -nodeUrl => undef,
                -geneUrl => 'https://example.invalid/gene/<REPLACE_THIS>');
            like($selected->graph->as_text, qr/\bQUERY\b/,
                'A direct annotation is displayed even when its term is the graph root');
            $selected->showGraph;
            like($selected->imageMap // '', qr{https://example[.]invalid/gene/QUERY},
                'A gene directly annotated to the graph root gets its link');
        }
        my $dot = $view->graph->as_text;
        my ($node) = $dot =~ /node\d+\s*\[([^\]]*?\blabel="[^"]*?GO:9000002"[^\]]*)\]/;
        like($node // '', qr/\bfillcolor="?\Q$color\E\b/, "p-value $pvalue selects $color");
        like($dot, qr/\bQUERY\b/, "p-value $pvalue keeps the contributing gene");
        unlike($dot, qr/ROOT_ONLY|GO:9999999/, "p-value $pvalue omits filtered annotations");
        if ($pvalue == 0) {
            is($view->createImage, $view->imageFile, 'Image-only enrichment returns its image path');
            ok(-s $view->imageFile, 'Image-only enrichment writes an image');
            ok(!defined $view->imageMap, 'Image-only enrichment does not build an image map');
        }
        my $image = GD::Image->new($view->showGraph);
        ok($image, "p-value $pvalue renders a readable image");
        my ($x, $y) = ($view->imageMap // '') =~
            m{coords='(\d+),(\d+),\d+,\d+' href='https://example[.]invalid/GO:9000002'}i;
        my $fill = $image && defined $x ? [$image->rgb($image->getPixel($x, $y))] : undef;
        is_deeply($fill, $rgb, "p-value $pvalue colors the raster term box");
    }
};

subtest 'Enrichment legend placement follows image size' => sub {
    for my $case (['narrow-tall', 500, 1000, [0, 1]], ['wide-tall', 900, 1000, [1, 0]],
        ['wide-short', 900, 200, [0, 0]], ['narrow-above-height-cutoff', 500, 762.5, [0, 1]]) {
        my ($name, $width, $height, $expected_rows) = @{$case};
        my $legend = GO::View->new(%view_args, -goid => 'GO:0008150',
            -annotationProvider => bless({}, 'UnusedAnnotationProvider'), -aspect => 'P',
            -termFinder => [{
                NODE => $ontology->nodeFromId('GO:0008150'),
                CORRECTED_PVALUE => 0.005, ANNOTATED_GENES => {},
            }],
            -imageName => $name);
        {
            no warnings 'redefine';
            local *GraphViz::as_text = sub { return <<"DOT" };
digraph test {
    graph [bb="0,0,$width,$height"];
    node1 [label="biological_process\\nGO:0008150", pos="200,100", width=2, height=0.5];
}
DOT
            $legend->showGraph;
        }

        my $image = GD::Image->new($legend->imageFile);
        ok($image, "$name produces a readable image");
        next unless $image;
        my @rows;
        for my $y (6, 26) {
            my $cyan_pixels = grep {
                join(',', $image->rgb($image->getPixel($_, $y))) eq '127,255,255'
            } 0 .. $image->width - 1;
            push @rows, $cyan_pixels > 10 ? 1 : 0;
        }
        is_deeply(\@rows, $expected_rows, "$name places the fourth legend swatch in the expected row");
        my @root_links = ($legend->imageMap // '') =~
            m{coords='\d+,(\d+),\d+,\d+' href='https://example[.]invalid/GO:0008150'}ig;
        my $expected_y = int(($height - 100) * 0.8 + 17 + ($name =~ /^narrow/ ? 15 : 0));
        is($root_links[-1], $expected_y, "$name positions the root box below the legend");

    }
};

subtest 'Successive renders use their own layout and image map' => sub {
    my $view = GO::View->new(%view_args, -goid => 'GO:0008150',
        -annotationProvider => bless({}, 'UnusedAnnotationProvider'), -aspect => 'P',
        -termFinder => [{
            NODE => $ontology->nodeFromId('GO:0008150'),
            CORRECTED_PVALUE => 0.005, ANNOTATED_GENES => {},
        }],
        -imageName => 'successive-renders');

    my $height = 1000;
    no warnings qw(redefine once);
    local *GraphViz::as_text = sub {
        return "digraph test {}\n" unless defined $height;
        return <<"DOT";
digraph test {
    graph [bb="0,0,500,$height"];
    node1 [label="biological_process\\nGO:0008150", pos="200,100", width=2, height=0.5];
}
DOT
    };

    for my $case ([1000, 752], [200, 97]) {
        my ($layout_height, $expected_y) = @{$case};
        $height = $layout_height;
        $view->showGraph;
        my @root_links = ($view->imageMap // '') =~
            m{coords='\d+,(\d+),\d+,\d+' href='https://example[.]invalid/GO:0008150'}ig;
        is($root_links[-1], $expected_y, "Layout height $height determines the root link position");
    }

    my $image = GD::Image->new($view->imageFile);
    my $format = $view->imageFile =~ /\.gif\z/ ? 'gif' : 'png';
    my $encoded = $image->$format;
    local *GraphViz::as_gif = sub { return $encoded };
    local *GraphViz::as_png = sub { return $encoded };
    undef $height;
    is($view->showGraph, $view->imageFile, 'Fallback render returns the image path');
    ok(!defined $view->imageMap, 'Fallback render clears the map from the previous image');

    $height = 200;
    $view->showGraph;
    ok(defined $view->imageMap, 'A subsequent mapped render publishes a fresh map');
    is($view->createImage, $view->imageFile, 'Image-only render returns the image path');
    ok(!defined $view->imageMap, 'Image-only render clears the previous map');
};

subtest 'Branching ontology depth and shared descendants' => sub {
    my $path = File::Spec->catfile($directory, 'branching.obo');
    open my $fixture, '>', $path or die "Cannot write $path: $!";
    print {$fixture} "format-version: 1.2\n";
    for my $term (
        ['0008150', 'biological_process'],
        ['9100001', 'left branch', '0008150'],
        ['9100002', 'right branch', '0008150'],
        ['9100003', 'shared descendant', '9100001', '9100002'],
        ['9100004', 'first deep term', '9100003'],
        ['9100005', 'second deep term', '9100003'],
    ) {
        my ($id, $name, @parents) = @{$term};
        print {$fixture} "\n[Term]\nid: GO:$id\nname: $name\nnamespace: biological_process\n";
        print {$fixture} "is_a: GO:$_\n" for @parents;
    }
    close $fixture or die "Cannot close $path: $!";
    my $branching = GO::OntologyProvider::OboParser->new(ontologyFile => $path, aspect => 'P');

    my $graph_sets = sub {
        my ($view) = @_;
        my $dot = $view->graph->as_text;
        my %goid_for = $dot =~ /^\s*(node\d+)\s*\[[^\]]*?\blabel="[^"]*?GO:(\d+)"/gm;
        my @edges;
        while ($dot =~ /\b(node\d+)\s*->\s*(node\d+)\b/g) {
            push @edges, "$goid_for{$1}:$goid_for{$2}";
        }
        return ([sort values %goid_for], [sort @edges]);
    };

    for my $limit (1, 2, 3, 4, 5, 20) {
        my $config = File::Spec->catfile($directory, "branching-$limit.conf");
        open my $settings, '>', $config or die "Cannot write $config: $!";
        print {$settings} "maxNode = $limit\n";
        close $settings or die "Cannot close $config: $!";

        my $view = GO::View->new(%view_args, -ontologyProvider => $branching,
            -configFile => $config, -goid => 'GO:0008150');
        my ($nodes, $edges) = $graph_sets->($view);
        my @expected_nodes = qw(0008150 9100001 9100002);
        my @expected_edges = qw(0008150:9100001 0008150:9100002);
        if ($limit >= 3) {
            push @expected_nodes, '9100003';
            push @expected_edges, qw(9100001:9100003 9100002:9100003);
        }
        if ($limit >= 5) {
            push @expected_nodes, qw(9100004 9100005);
            push @expected_edges, qw(9100003:9100004 9100003:9100005);
        }
        is_deeply($nodes, \@expected_nodes, "Descendant nodes at limit $limit");
        is_deeply($edges, \@expected_edges, "Descendant edges at limit $limit");
    }

    for my $limit (2, 20) {
        for my $case (
            ['9100001', [qw(0008150 9100001)], [qw(0008150:9100001)]],
            ['9100003', [qw(0008150 9100001 9100002 9100003)],
                [qw(0008150:9100001 0008150:9100002 9100001:9100003 9100002:9100003)]],
        ) {
            my ($selected, $expected_nodes, $expected_edges) = @{$case};
            my $view = GO::View->new(%view_args, -ontologyProvider => $branching,
                -configFile => File::Spec->catfile($directory, "branching-$limit.conf"),
                -goid => "GO:$selected", -treeType => 'up');
            my ($nodes, $edges) = $graph_sets->($view);
            is_deeply($nodes, $expected_nodes, "Ancestor nodes for GO:$selected at limit $limit");
            is_deeply($edges, $expected_edges, "Ancestor edges for GO:$selected at limit $limit");
        }
    }
};

done_testing();
