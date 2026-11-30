use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use MIME::Base64 qw(decode_base64);
use RmlUi;

plan skip_all => 'set RMLUI_TEST_WINDOW=1 for native image tests'
    unless $ENV{RMLUI_TEST_WINDOW};

my $dir = tempdir(CLEANUP => 1);
my $png = decode_base64('iVBORw0KGgoAAAANSUhEUgAAAA0AAAAHCAYAAADTcMcaAAAAF0lEQVR4nGO8k2LUwEAiYCJVw6gmJAAA2TICACEpdW8AAAAASUVORK5CYII=');
my $jpeg = decode_base64('/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAALABEDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAX/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFQEBAQAAAAAAAAAAAAAAAAAAAAb/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwCcAm1wAA//2Q==');
sub write_file {
    my ($name, $data) = @_;
    my $path = File::Spec->catfile($dir, $name);
    open my $fh, '>:raw', $path or die "open $path: $!";
    print {$fh} $data or die "write $path: $!";
    close $fh or die "close $path: $!";
    return $path;
}
write_file('alpha.png', $png);
write_file('photo.jpg', $jpeg);
write_file('broken.png', substr($png, 0, 40));
my $document = write_file('images.rml', <<'RML');
<rml><head><title>Native images</title></head><body>
<img id="png" src="alpha.png"/>
<img id="jpg" src="photo.jpg"/>
<img id="broken" src="broken.png"/>
<img id="missing" src="missing.png"/>
</body></rml>
RML

my $ctx = RmlUi::open_window(title => 'Image smoke test', width => 320, height => 240);
my $doc = $ctx->load_document($document);
ok($doc, 'document and relative asset paths');
$ctx->process_events;
$ctx->set_density_independent_pixel_ratio(1);
$doc->show;
ok($ctx->update, 'layout with valid, malformed and missing assets');
my $png_element = $doc->get_element_by_id('png');
my $jpeg_element = $doc->get_element_by_id('jpg');
is_deeply([$png_element->client_size], [13, 7], 'PNG intrinsic dimensions');
is_deeply([$jpeg_element->client_size], [17, 11], 'JPEG intrinsic dimensions');
ok($ctx->render, 'render decoded images and handle failures');
my $broken = $doc->get_element_by_id('broken');
$broken->set_attribute('src', 'alpha.png');
ok($ctx->update, 'replace malformed asset with valid image');
is_deeply([$broken->client_size], [13, 7], 'replacement image loads');
ok($ctx->render, 'render replacement');
RmlUi::shutdown();
ok(!$ctx->is_valid, 'release image resources on shutdown');
done_testing;
