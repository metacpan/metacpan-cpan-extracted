package EV::Telegram::TDLib::Widgets;

use strict;
use warnings;
use Carp qw(croak);
use MIME::Base64 ();

our $VERSION = '0.08';

=head1 NAME

EV::Telegram::TDLib::Widgets - HTML widget methods for EV::Telegram::TDLib

=head1 DESCRIPTION

One of the mixins L<EV::Telegram::TDLib> inherits from. It has no
interface of its own and is not meant to be used directly: loading the
main module loads this one, and its methods are called on a client.

They are documented together with the rest of the API, under
L<EV::Telegram::TDLib/"Widgets mixin">.

=cut

sub CLONE_SKIP { 1 }


my %QUERY_SOURCE = (
    updateNewWidgetQuery           => 'message',
    updateNewInlineWidgetQuery     => 'inline',
    updateNewWidgetCopyQuery       => 'copy',
    updateNewBotProfileWidgetQuery => 'profile',
);

our %UPDATES = map { $_ => \&update_widget_query } keys %QUERY_SOURCE;

sub update_widget_query {
    my ($self, $obj) = @_;
    my $cb = $self->{on_widget_query} or return;
    my %q = (
        source => $QUERY_SOURCE{ $obj->{'@type'} },
        type   => ($obj->{query_type} // {})->{'@type'},
        data   => MIME::Base64::decode_base64($obj->{data} // ''),
    );
    for my $k (qw(id sender_user_id chat_id message_id inline_message_id
                  chat_instance chat_type query_type wallet_card)) {
        $q{$k} = $obj->{$k} if defined $obj->{$k};
    }
    $q{widget_id} = $obj->{widget_id} if $obj->{widget_id};
    $self->guarded($cb, \%q);
}

sub on_widget_query {
    my ($self, $cb) = @_;
    $self->{on_widget_query} = $cb if @_ > 1;
    return $self->{on_widget_query};
}

sub answer_widget_query {
    my ($self, @args) = @_;
    my $cb = ref $args[-1] eq 'CODE' ? pop @args : sub {};
    no_extra('answer_widget_query', 2, \@args);
    my ($id, $data) = @args;
    need('widget_query_id, data', $id, $data);
    $self->send({ '@type' => 'answerWidgetQuery',
                  widget_query_id => plain_text('a widget query id', $id),
                  data => plain_text('the answer', $data) }, $cb);
    return;
}

sub send_widget {
    my ($self, @args) = @_;
    my $cb = ref $args[-1] eq 'CODE' ? pop @args : sub {};
    my ($chat_id, $html, @rest) = @args;
    my %opt = opts(@rest);
    need('chat_id, html', $chat_id, $html);
    $html = plain_text('the widget HTML', $html);
    croak 'a widget needs some HTML' unless length $html;
    my $caption = $self->format_text($opt{caption} // '', $opt{parse_mode});
    if (($caption->{'@type'} // '') eq 'error') { $cb->(undef, $caption); return }
    $self->send_content($chat_id, {
        '@type'                  => 'inputMessageWidget',
        html                     => $html,
        width                    => num('width', $opt{width} // 0),
        height                   => num('height', $opt{height} // 0),
        public_data              => plain_text('public_data', $opt{public_data}),
        chat_data                => plain_text('chat_data', $opt{chat_data}),
        caption                  => $caption,
        show_caption_above_media => json_bool($opt{caption_above}),
        allow_queries            => json_bool($opt{allow_queries}),
        is_shared                => json_bool($opt{shared}),
    }, \%opt, $cb);
    return;
}

sub send_shared_widget {
    my ($self, @args) = @_;
    my $cb = ref $args[-1] eq 'CODE' ? pop @args : sub {};
    my ($chat_id, $widget_id, @rest) = @args;
    my %opt = opts(@rest);
    need('chat_id, widget_id', $chat_id, $widget_id);
    my $caption = $self->format_text($opt{caption} // '', $opt{parse_mode});
    if (($caption->{'@type'} // '') eq 'error') { $cb->(undef, $caption); return }
    $self->send_content($chat_id, {
        '@type'                  => 'inputMessageSharedWidget',
        widget_id                => plain_text('a widget id', $widget_id),
        chat_data                => plain_text('chat_data', $opt{chat_data}),
        caption                  => $caption,
        show_caption_above_media => json_bool($opt{caption_above}),
    }, \%opt, $cb);
    return;
}

# TDLib ignores a value whose edit flag is off, so the flag follows whether
# the caller gave the value
sub widget_edits {
    my ($what, $public, $chat) = @_;
    croak "$what needs public_data or chat_data"
        unless defined $public || defined $chat;
    return (
        edit_public_data => json_bool(defined $public),
        public_data      => plain_text('public_data', $public),
        edit_chat_data   => json_bool(defined $chat),
        chat_data        => plain_text('chat_data', $chat),
    );
}

sub edit_widget {
    my ($self, @args) = @_;
    my $cb = ref $args[-1] eq 'CODE' ? pop @args : sub {};
    my ($chat_id, $message_id, @rest) = @args;
    my %opt = opts(@rest);
    need('chat_id, message_id', $chat_id, $message_id);
    $self->send({ '@type' => 'editMessageWidgetData',
                  chat_id => 0 + $chat_id, message_id => 0 + $message_id,
                  widget_edits('edit_widget', $opt{public_data}, $opt{chat_data}),
                }, $cb);
    return;
}

sub edit_inline_widget {
    my ($self, @args) = @_;
    my $cb = ref $args[-1] eq 'CODE' ? pop @args : sub {};
    my ($id, @rest) = @args;
    my %opt = opts(@rest);
    need('inline_message_id', $id);
    $self->send({ '@type' => 'editInlineMessageWidgetData',
                  inline_message_id => plain_text('an inline message id', $id),
                  widget_edits('edit_inline_widget', $opt{public_data}, $opt{chat_data}),
                }, $cb);
    return;
}

sub edit_shared_widget {
    my ($self, @args) = @_;
    my $cb = ref $args[-1] eq 'CODE' ? pop @args : sub {};
    my ($widget_id, $data, @rest) = @args;
    my %opt = opts(@rest);
    need('widget_id, public_data', $widget_id, $data);
    $self->send({ '@type' => 'editWidgetData',
                  widget_id => plain_text('a widget id', $widget_id),
                  public_data => plain_text('public_data', $data),
                  cache_time => num('cache_time', $opt{cache_time} // 0) }, $cb);
    return;
}

sub edit_profile_widget {
    my ($self, @args) = @_;
    my $cb = ref $args[-1] eq 'CODE' ? pop @args : sub {};
    my ($data, @rest) = @args;
    my %opt = opts(@rest);
    need('public_data', $data);
    $self->send({ '@type' => 'editBotProfileWidgetData',
                  public_data => plain_text('public_data', $data),
                  cache_time => num('cache_time', $opt{cache_time} // 0) }, $cb);
    return;
}

sub edit_profile_widget_for {
    my ($self, @args) = @_;
    my $cb = ref $args[-1] eq 'CODE' ? pop @args : sub {};
    no_extra('edit_profile_widget_for', 2, \@args);
    my ($user_id, $data) = @args;
    need('user_id, chat_data', $user_id, $data);
    $self->send({ '@type' => 'editBotProfileWidgetChatData',
                  user_id => 0 + $user_id,
                  chat_data => plain_text('chat_data', $data) }, $cb);
    return;
}

sub query_widget {
    my ($self, @args) = @_;
    my $cb = ref $args[-1] eq 'CODE' ? pop @args : sub {};
    my ($chat_id, $message_id, $data, @rest) = @args;
    my %opt = opts(@rest);
    need('chat_id, message_id, data', $chat_id, $message_id, $data);
    $self->send({ '@type' => 'getWidgetQueryAnswer',
                  chat_id => 0 + $chat_id, message_id => 0 + $message_id,
                  query_type => { '@type' => 'widgetQueryTypeData',
                                  with_wallet => json_bool($opt{with_wallet}) },
                  data => tl_bytes('widget query data', $data) }, $cb);
    return;
}

1;
