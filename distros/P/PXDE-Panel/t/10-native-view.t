use v5.36;
use utf8;
use Test::More;
use PXDE::Panel::View;
use File::Basename qw(dirname);
use File::Spec;
BEGIN {
    eval { require RmlUi; RmlUi->VERSION('0.05'); 1 } or do {
        die $@ if $ENV{PXDE_PANEL_REQUIRE_NATIVE};
        plan skip_all => 'RmlUi 0.05 needed for native DOM tests';
    };
}
{
    package PanelLog;
    sub log_message ($self, $level, $message) {
        push $self->{warnings}->@*, $message if $level <= 3;
    }
}
my $log = bless { warnings => [] }, 'PanelLog';
RmlUi::initialize(system => $log);
my $font = File::Spec->catfile(dirname($INC{'RmlUi.pm'}), 'RmlUi', 'fonts', 'LatoLatin-Regular.ttf');
ok RmlUi::load_font_face($font), 'load bundled font for layout tests';
my $ctx = RmlUi::create_context('panel-test', 800, 36);
my $rml = PXDE::Panel::View->document;
$rml =~ s/body \{/body { font-family: LatoLatin;/;
my $doc = $ctx->load_document_from_string($rml);
my @actions;
my $view = PXDE::Panel::View->new(document => $doc,
    on_action => sub (@args) { push @actions, \@args });
my $state = { managed => 1, windows => [
    { xid => 42, title => q~Café <button id="fake"> & {{literal}}~, workspace => 0 },
], current_workspace => 0, active_window => 42, workspace_count => 2,
    workspace_names => ['Main', 'Code'] };
$view->render($state);
$doc->show;
$ctx->update;
my $task = $doc->get_element_by_id('task-42');
ok $task, 'native task element created';
ok !$doc->get_element_by_id('fake'), 'window title cannot create native elements';
$task->dispatch_event('click', { button => 0 });
is_deeply $actions[-1], ['minimize_window', 42], 'native delegated task click';
$doc->get_element_by_id('workspace-1')->dispatch_event('click', { button => 0 });
is_deeply $actions[-1], ['switch_workspace', 1], 'native delegated workspace click';
$state->{windows}[0]{hidden} = 1;
$view->render($state);
ok !$task->is_valid, 'replaced task handle invalidated';
$doc->get_element_by_id('task-42')->dispatch_event('click', { button => 0 });
is_deeply $actions[-1], ['activate_window', 42], 'listener survives button replacement';
for (1..100) {
    $state->{windows}[0]{title} = "Title $_";
    $view->render($state);
    $doc->get_element_by_id('task-42')->dispatch_event('click', { button => 0 });
}
is scalar @actions, 103, 'repeated replacements do not accumulate listeners';
$state->{windows} = [map { { xid => $_, title => "A long application title $_", workspace => 0 } } 1..40];
$state->{workspace_count} = 20;
$state->{workspace_names} = [map { "Workspace $_" } 1..20];
$doc->get_element_by_id('clock')->set_inner_rml('23:59');
$view->render($state);
$ctx->update;
for my $id (qw(tasks workspaces)) {
    my $element = $doc->get_element_by_id($id);
    my ($x, $y, $w, $h) = $element->bounding_box;
    cmp_ok $w, '>', 0, "$id keeps visible space";
    cmp_ok $y, '>=', 0, "$id stays below top edge";
    cmp_ok $y + $h, '<=', 36, "$id fits panel height";
    my ($scroll_width) = $element->scroll_size;
    my ($client_width) = $element->client_size;
    cmp_ok $scroll_width, '>', $client_width, "$id overflows horizontally";
    $element->set_scroll_offset(100, 0);
    cmp_ok(($element->scroll_offset)[0], '>', 0, "$id can scroll to hidden buttons");
}
my ($cx, $cy, $cw, $ch) = $doc->get_element_by_id('clock')->bounding_box;
cmp_ok $cx + $cw, '<=', 800, 'crowded rows leave clock inside panel';
cmp_ok $cw, '>', 20, 'clock retains readable width';
is_deeply $log->{warnings}, [], 'styles and layout produce no native warnings';
$view->render(undef, 'Desktop unavailable');
ok !$doc->get_element_by_id('task-42'), 'failure removes native controls';
$doc->close;
$ctx->update;
RmlUi::shutdown();
done_testing;
