use v5.36;
use utf8;
use Test::More;
use Storable qw(dclone);
use MIME::Base64 qw(encode_base64);
use PXDE::Panel::View;

# A small DOM double keeps policy tests usable without the graphical stack.
{
    package Slot;
    sub new ($class, $id) { bless { id => $id, writes => 0 }, $class }
    sub id ($s) { $s->{id} }
    sub parent_element ($s) { $s->{parent} }
    sub add_event_listener ($s, $name, $cb) { $s->{click} = $cb }
    sub set_inner_rml ($s, $text) { $s->{rml} = $text; ++$s->{writes} }
    package Document;
    sub get_element_by_id ($s, $id) { $s->{$id} //= Slot->new($id) }
}
my $doc = bless {}, 'Document';
my @actions;
my $view = PXDE::Panel::View->new(document => $doc,
    on_action => sub (@args) { push @actions, \@args });
my $state = { managed => 1, active_window => 10, current_workspace => 0,
    workspace_count => 3, workspace_names => ['Main', 'Code & <test>', ''],
    windows => [
        { xid => 10, title => 'Editor', workspace => 0 },
        { xid => 11, title => 'Other', workspace => 1 },
        { xid => 12, title => 'Sticky', workspace => 0xffffffff },
        { xid => 13, title => 'Dock', workspace => 0, skip_taskbar => 1 },
        { xid => 14, title => 'Minimized', workspace => 0, hidden => 1 },
        { xid => 15, title => '', workspace => undef },
    ] };
$view->render(undef);
like $doc->{tasks}{rml}, qr/Connecting/, 'startup feedback';
is_deeply [$view->action('task-10')], [], 'no control before snapshot';
$view->render($state);
is_deeply [map { $_->{xid} } $view->tasks($state)], [10, 12, 14, 15],
    'current, sticky, minimized and unknown-workspace tasks; skip-taskbar excluded';
like $doc->{tasks}{rml}, qr/id="task-10" class="task active"/, 'active task';
like $doc->{tasks}{rml}, qr/id="task-14" class="task hidden"/, 'minimized task';
like $doc->{tasks}{rml}, qr/>Untitled</, 'untitled fallback';
like $doc->{workspaces}{rml}, qr/id="workspace-0" class="workspace active"/, 'current workspace';
like $doc->{workspaces}{rml}, qr/Code &amp; &lt;test&gt;/, 'workspace labels escaped';
like $doc->{workspaces}{rml}, qr/>3</, 'one-based fallback label';
is_deeply [$view->action('task-10')], ['minimize_window', 10], 'active click minimizes';
is_deeply [$view->action('task-14')], ['activate_window', 14], 'hidden click restores via activation';
is_deeply [$view->action('task-12')], ['activate_window', 12], 'inactive click activates';
is_deeply [$view->action('workspace-1')], ['switch_workspace', 1], 'zero-based workspace control';
for my $id (qw(task-11 task-13 task-99 workspace-0 workspace-3 workspace--1 bad)) {
    is_deeply [$view->action($id)], [], "ignore unavailable target $id";
}
my $writes = $doc->{tasks}{writes};
my $workspace_writes = $doc->{workspaces}{writes};
$view->render(dclone($state));
is $doc->{tasks}{writes}, $writes, 'unchanged snapshot preserves buttons';
is $doc->{workspaces}{writes}, $workspace_writes, 'unchanged workspaces preserve buttons';
my $button = Slot->new('task-12');
my $text = Slot->new('');
$text->{parent} = $button;
$doc->{tasks}{click}->({ target => $text, parameters => { button => 0 } });
is_deeply $actions[-1], ['activate_window', 12], 'delegated click walks from child to button';
$doc->{tasks}{click}->({ target => $button, parameters => { button => 1 } });
is scalar @actions, 1, 'ignore secondary button';
$state->{windows}[0]{title} = q~Café <button id="task-99"> & '{{value}~;
$view->render($state);
like $doc->{tasks}{rml}, qr/Café &lt;button id=&quot;task-99&quot;&gt; &amp; &#39;&#123;&#123;value&#125;/,
    'Unicode preserved; markup, quotes and binding syntax escaped';
unlike $doc->{tasks}{rml}, qr/<button id="task-99"/, 'title cannot inject a control';
$state->{windows}[0]{hidden} = 1;
$view->render($state);
is_deeply [$view->action('task-10')], ['activate_window', 10], 'hidden overrides stale active ID';
$state->{current_workspace} = 1;
$state->{active_window} = 11;
$view->render($state);
is_deeply [map { $_->{xid} } $view->tasks($state)], [11, 12, 15], 'workspace change replaces tasks';
is_deeply [$view->action('task-10')], [], 'old workspace target ignored';
$state->{windows}[1]{workspace} = 0;
$view->render($state);
unlike $doc->{tasks}{rml}, qr/id="task-11"/, 'moving window removes it from current workspace';
push $state->{windows}->@*, { xid => 16, title => 'New window', workspace => 1 };
$view->render($state);
like $doc->{tasks}{rml}, qr/id="task-16"/, 'new window appears';
pop $state->{windows}->@*;
$state->{workspace_count} = 1;
$state->{workspace_names} = ['Renamed'];
$view->render($state);
unlike $doc->{tasks}{rml}, qr/id="task-16"/, 'closed window disappears';
unlike $doc->{workspaces}{rml}, qr/workspace-1/, 'workspace count shrink removes button';
like $doc->{workspaces}{rml}, qr/Renamed/, 'workspace rename updates';
$state->{current_workspace} = undef;
$view->render($state);
is scalar($view->tasks($state)), 5, 'missing current desktop shows all non-skipped tasks';
$state->{managed} = 0;
$view->render($state);
like $doc->{tasks}{rml}, qr/No EWMH/, 'unmanaged server feedback';
is $doc->{workspaces}{rml}, '', 'unmanaged desktop has no workspace controls';
is_deeply [$view->action('task-10')], [], 'unmanaged controls disabled';
$view->render(undef, 'Desktop unavailable');
like $doc->{tasks}{rml}, qr/Desktop unavailable/, 'worker loss clears task list';
is_deeply [$view->action('task-10')], [], 'worker loss disables stale controls';
$doc->{tasks}{click}->({ target => $button, parameters => {} });
is scalar @actions, 1, 'stale event sends no request';
# Shared icon slots persist across workspace changes, and stale images retire
# only after their DOM references disappear.
my $icon_doc = bless {}, 'Document';
my (@registered, @removed);
my %live;
my $icon_view = PXDE::Panel::View->new(document => $icon_doc,
    on_action => sub {},
    register_image => sub ($name, $w, $h, $bytes) {
        push @registered, [$name, $w, $h, $bytes];
        $live{$name} = $bytes;
        return 1;
    },
    remove_image => sub ($name) {
        unlike $icon_doc->{tasks}{rml}, qr/\?rmlui-image:\Q$name\E"/, 'retired image no longer referenced';
        push @removed, $name;
        delete $live{$name};
        return 1;
    });
sub icon ($bytes) { +{ width => 1, height => 1, rgba_base64 => encode_base64($bytes, '') } }
my $one = icon(pack('C4', 255, 0, 0, 128));
my $two = icon(pack('C4', 0, 255, 0, 255));
my $desktop = { managed => 1, current_workspace => 0, workspace_count => 2, workspace_names => [],
    windows => [
        { xid => 10, workspace => 0, title => 'A', icon => $one },
        { xid => 11, workspace => 1, title => 'B', icon => $one },
        { xid => 12, workspace => 0, title => 'C', icon => { width => 999999, height => 1, rgba_base64 => 'x' } },
        { xid => 13, workspace => 0, title => 'D', icon => { width => 1, height => 1, rgba_base64 => 'AAAA!!!!' } },
    ] };
$icon_view->render($desktop);
is scalar @registered, 1, 'duplicate images use one slot';
is_deeply $registered[0], ['panel-icon-0', 1, 1, pack('C4', 255, 0, 0, 128)], 'straight RGBA passed to renderer';
like $icon_doc->{tasks}{rml}, qr/\?rmlui-image:panel-icon-0/, 'native image reference';
is scalar(() = $icon_doc->{tasks}{rml} =~ /class="task-fallback"/g), 2, 'malformed icon data uses fallback';
$desktop->{windows}[0]{title} = 'Renamed';
$icon_view->render($desktop);
is scalar @registered, 1, 'title change keeps texture';
$desktop->{current_workspace} = 1;
$icon_view->render($desktop);
is scalar @registered, 1, 'workspace change keeps shared texture';
is scalar @removed, 0, 'no unused texture released yet';
$desktop->{windows}[1]{icon} = $two;
$icon_view->render($desktop);
is scalar @registered, 2, 'new pixels use second slot while old icon remains';
like $icon_doc->{tasks}{rml}, qr/\?rmlui-image:panel-icon-1/, 'updated task source';
shift $desktop->{windows}->@*;
$icon_view->render($desktop);
is_deeply \@removed, ['panel-icon-0'], 'closed window releases unused texture';
$desktop->{windows}[0]{icon} = $one;
$icon_view->render($desktop);
is $registered[-1][0], 'panel-icon-0', 'reuse a bounded slot name';
$icon_view->render(undef, 'Desktop unavailable');
is_deeply \%live, {}, 'worker failure releases all images';
done_testing;
