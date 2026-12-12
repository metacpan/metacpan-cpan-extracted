package SimpleDNSPlus::Operations::Server;

use 5.014;
use strict;
use warnings;

use Scalar::Util qw(blessed);

use SimpleDNSPlus::Arguments;
use SimpleDNSPlus::Operations;
use SimpleDNSPlus::Settings;

our $VERSION = '4.00';

SimpleDNSPlus::Operations->declare(
  clear_cache  => { v1 => '5.0', v2 => '8.0' },
  ip_block     => { v2 => '8.0' },
  options      => { v2 => '8.0' },
  plugin_state => { v2 => '8.0' },
  plugins      => { v2 => '8.0' },
  set_ip_block => { v2 => '8.0' },
  set_options  => { v2 => '8.0' },
  set_plugins  => { v2 => '8.0' },
  statistics   => { v1 => '5.0', v2 => '8.0' },
);

my $CHECK    = 'SimpleDNSPlus::Arguments';
my $SETTINGS = 'SimpleDNSPlus::Settings';

# The ID of a plug-in instance is a GUID, and it goes in the path of the request.
my $GUID = qr/\A[[:xdigit:]]{8}(?:-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}\z/;

# A server that is told to change how its HTTP API is reached starts that API again at
# once, and the request that told it to gets no answer.
my $CUTS_THE_CONNECTION = qr/\AHTTPAPI_/;

sub statistics {
  my ($self) = @_;
  return $self->_perform('statistics');
}

sub clear_cache {
  my ($self) = @_;
  return $self->_perform('clear_cache');
}

sub options {
  my ($self) = @_;
  return $self->_perform('options');
}

sub set_options {
  my ($self, @changes) = @_;
  return $self->_perform('set_options', _changes('option', @changes));
}

sub ip_block {
  my ($self) = @_;
  return $self->_perform('ip_block');
}

sub set_ip_block {
  my ($self, @changes) = @_;
  return $self->_perform('set_ip_block', _changes('IP blocking setting', @changes));
}

sub plugins {
  my ($self) = @_;
  return $self->_perform('plugins');
}

sub set_plugins {
  my ($self, @changes) = @_;
  return $self->_perform('set_plugins', _changes('plug-in setting', @changes));
}

sub plugin_state {
  my ($self, $id) = @_;
  $CHECK->refuse('id', 'The ID of the plug-in instance is required') if !defined $id;
  $CHECK->refuse('id', "The ID of a plug-in instance is a GUID: '$id'")
    if $id !~ $GUID;
  return $self->_perform('plugin_state', $id);
}

# The changes as names and values, which is all that can be said of them before the
# server is asked what it has.
sub _changes {
  my ($what, @changes) = @_;
  $CHECK->refuse('changes', "Which ${what}s? None was given")     if !@changes;
  $CHECK->refuse('changes', "Each $what is a name and its value") if @changes % 2;
  my %changes = @changes;
  return \%changes;
}

# The changes in the types the server has each of them in. A server answers that all is
# well to a name it does not have, so a name is looked for in what it has.
sub _typed_changes {
  my ($has, $changes, $what) = @_;
  my %typed;
  for my $name (sort keys %{$changes}) {
    $CHECK->refuse($name, "The server has no $what '$name'") if !exists $has->{$name};
    $typed{$name} = $SETTINGS->typed_like($has->{$name}, $changes->{$name}, $name);
  }
  return \%typed;
}

#
# Through the API v. 1
#

# The same sections and items as the API v. 2 has, from the attributes of the XML.
sub _v1_statistics {
  my ($self)   = @_;
  my $status   = $self->_v1->xml('status', format => 'xml');
  my @sections = map { _v1_statistics_section($_) } $status->children('section');
  return { Sections => \@sections };
}

sub _v1_statistics_section {
  my ($section) = @_;
  my @items = map { _v1_statistics_item($_) } $section->children('item');
  return { ID => $section->attribute('id'), Text => $section->attribute('text'), Items => \@items };
}

sub _v1_statistics_item {
  my ($item) = @_;
  my $value  = $item->attribute('value');
  my %item   = (
    ID    => $item->attribute('id'),
    Text  => $item->attribute('text'),
    Value => ($value // q{}) =~ /\A-?\d+\z/ ? 0 + $value : $value,
  );
  my $value_text = $item->attribute('valueText');
  $item{ValueText} = $value_text if defined $value_text;
  return \%item;
}

sub _v1_clear_cache {
  my ($self) = @_;
  $self->_v1->change('clearcache');
  return;
}

#
# Through the API v. 2
#

sub _v2_statistics {
  my ($self) = @_;
  return $self->_v2->object(['statistics']);
}

sub _v2_clear_cache {
  my ($self) = @_;
  $self->_v2->request(DELETE => ['cache']);
  return;
}

sub _v2_options {
  my ($self) = @_;
  return $self->_v2->object(['options']);
}

# The server merges what it is sent into its options, so only the changes go.
sub _v2_set_options {
  my ($self, $changes) = @_;
  my $typed = _typed_changes($self->_v2->exact_object(['options']), $changes, 'option');
  my $cuts  = grep { $_ =~ $CUTS_THE_CONNECTION } keys %{$typed};
  my $sent  = eval { $self->_v2->request(PATCH => ['options'], json => $typed); 1 };
  my $error = $@;
  return if $sent || ($cuts && _is_no_answer($error));
  die $error;    ## no critic (ErrorHandling::RequireCarping)
}

sub _is_no_answer {
  my ($error) = @_;
  return blessed $error && $error->isa('SimpleDNSPlus::Error::Transport');
}

sub _v2_ip_block {
  my ($self) = @_;
  return $self->_v2->object(['ipblock']);
}

sub _v2_set_ip_block {
  my ($self, $changes) = @_;
  return $self->_v2_replace_settings(['ipblock'], $changes, 'IP blocking setting');
}

sub _v2_plugins {
  my ($self) = @_;
  return $self->_v2->object(['plugins']);
}

sub _v2_set_plugins {
  my ($self, $changes) = @_;
  return $self->_v2_replace_settings(['plugins'], $changes, 'plug-in setting');
}

# These settings are replaced as a whole. What the server has is read, and sent back with
# the changes made and with everything else as it came.
sub _v2_replace_settings {
  my ($self, $path, $changes, $what) = @_;
  my $has   = $self->_v2->exact_object($path);
  my $typed = _typed_changes($has, $changes, $what);
  $self->_v2->request(PUT => $path, json => $SETTINGS->merged($has, $typed));
  return;
}

# What a plug-in keeps of its own state is its own business, so it is given as the text
# it came as.
sub _v2_plugin_state {
  my ($self, $id) = @_;
  return $self->_v2->request(GET => ['plugins', $id, 'state'])->text;
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Operations::Server - The server itself

=head1 SYNOPSIS

  use SimpleDNSPlus;

  my $dns = SimpleDNSPlus->new(url => 'http://dns.example.net:8053');

  for my $section (@{ $dns->statistics->{Sections} }) {
    say "$section->{Text}:";
    say "  $_->{Text}: ", $_->{ValueText} // $_->{Value} for @{ $section->{Items} };
  }

  $dns->clear_cache;

  # Simple DNS Plus 8.0 and later
  my $options = $dns->options;
  $dns->set_options(DNS_In_MaxTCP => 50, DNS_Out_ViaIPv6 => 1);

  my $blocking = $dns->ip_block;
  $dns->set_ip_block(Blocked => [@{ $blocking->{Blocked} }, '192.0.2.66']);

=head1 DESCRIPTION

The methods of L<SimpleDNSPlus> that deal with the server itself: what it is doing and how
it is set up. They are part of that class: this is not a class to make objects of, and its
methods are called on a L<SimpleDNSPlus> object, as above.

What L<SimpleDNSPlus/OPERATIONS> says of every operation applies to these.

L</statistics> and L</clear_cache> are there on every version. The rest is only in the API
v. 2, which Simple DNS Plus has from 8.0 on: on an earlier server, or with a client that
was told to use the API v. 1, they die with a L<SimpleDNSPlus::Error::Unsupported>, and
C<< $dns->supports('options') >> is false. What the API v. 1 has of its own for the
configuration (C<getconfig>, C<updateconfig> and the commands for plug-ins) has another
shape altogether and no method here: L<SimpleDNSPlus/request> reaches it.

=head1 OPERATIONS

=head2 statistics

  my $statistics = $dns->statistics;

What the server is doing, as a hash reference with its C<Sections>, each with its
C<Items>:

  {
    Sections => [
      {
        ID    => 'general',
        Text  => 'General Status',
        Items => [
          { ID => 'state',  Text => 'Current state', Value => 1,     ValueText => 'Running' },
          { ID => 'uptime', Text => 'Server uptime', Value => 83687, ValueText => '23 hours, ...' },
          { ID => 'zones',  Text => 'DNS zones',     Value => 12 },
        ],
      },
      { ID => 'InReq', Text => 'DNS Requests Received', Items => [...] },
      ...
    ],
  }

Every version has the sections C<general>, C<InReq>, C<DropReq>, C<OutResp>, C<OutReq> and
C<InResp>. Their items are not the same on every version: a later one counts things that
an earlier one does not have. Every C<Value> seen was a whole number, and C<ValueText> is
there for the items that have their value in words too.

Through the API v. 2 the hash also has C<ReqPerSec>, a list of sixty numbers that the API
v. 1 has no equivalent of.

=head2 clear_cache

  $dns->clear_cache;

Empties the cache of DNS records that the server keeps from its recursive lookups.

=head2 options

  my $options = $dns->options;

The options of the server, which are what its Options dialog shows: a hash reference of
about a hundred of them by name, such as C<General_Name>, C<DNS_In_MaxTCP> or
C<Log_ActiveLog_Lines>. Most are numbers, texts, or C<1> and C<0> for true and false; a
few are lists or hashes. The names are those of the version of the server, and not all
the same on 8.0 and on 9.1.

B<Among them are stored passwords>, C<HTTPAPI_Password> and C<Remote_Password>, which the
server gives in a form that can be turned back into the password. That is the server's
doing, and it means that whoever may use the HTTP API can learn them. Treat what this
returns accordingly: do not log it or store it whole.

Simple DNS Plus 8.0 and later.

=head2 set_options

  $dns->set_options(DNS_In_MaxTCP => 50, DNS_Out_ViaIPv6 => 1);

Changes the options that are named and leaves the others as they are. All of them are
changed by one request, or none is.

A value is given as L</options> gives it, and L</HOW VALUES ARE SENT> describes what
becomes of it. An option that is a hash is changed key by key: only the keys that are
given change.

Dies with a L<SimpleDNSPlus::Error::Invalid> that names the option when the server has
no option of that name, with nothing changed. The server itself answers that all is well
to any name, so the module looks at the options the server has first; that is one more
request.

B<Options whose names begin with C<HTTPAPI_>> decide how the HTTP API itself is reached:
its port, its password, how a client proves who it is. A server that is told to change one
starts its HTTP API again at once, and the request that told it to gets no answer, only a
connection that is closed. The module expects that: when such an option is among the
changes and the connection is closed without an answer, C<set_options> returns as it does
after any change. It cannot ask the server whether the change was made, since the way to
reach it may be what has changed. Make a new L<SimpleDNSPlus> object for the server as it
is now, and look at its L</options>. This was seen with C<HTTPAPI_Auth> on 8.0 and 9.1 and
with C<HTTPAPI_EnableV1> on 9.1.

Simple DNS Plus 8.0 and later.

=head2 ip_block

  my $blocking = $dns->ip_block;

The settings of the IP blocking, as a hash reference:

  {
    AutoBlock => { Enabled => 0, MaxReqs => 250, WithinSecs => 5, Mode => 'RateLimit', FixedTime => 86400 },
    Blocked   => [],
    Trusted   => [],
  }

Simple DNS Plus 8.0 and later.

=head2 set_ip_block

  $dns->set_ip_block(AutoBlock => { Enabled => 1 });

Changes the parts of the IP blocking that are named, C<AutoBlock>, C<Blocked> or
C<Trusted>, and leaves the rest as it is. C<AutoBlock> is changed key by key, as above. A
list is replaced by the one that is given, so adding to one means giving all of it.

The server takes these settings whole and not in parts. The module reads them, makes the
changes and sends them back, which is two requests: see L</WHAT A CHANGE SENDS>.

Dies with a L<SimpleDNSPlus::Error::Invalid> for a part that the IP blocking does not
have, with nothing sent.

Take care with what is blocked: a server does what it is told, also when that is to stop
answering the address the request came from.

Simple DNS Plus 8.0 and later.

=head2 plugins

  my $plugins = $dns->plugins;

The plug-ins of the server, as a hash reference with the list of their C<Instances> and
what else the version has: C<First> on 8.0 and C<LocalZones> on 9.1 were seen. The servers
this module was tried with had no plug-in, so what an instance looks like is not
described here.

Simple DNS Plus 8.0 and later.

=head2 set_plugins

  $dns->set_plugins(Instances => \@instances);

Changes the parts of the plug-in settings that are named and leaves the rest as it is, in
the way of L</set_ip_block>: read, changed and sent back whole. It was tried with a
server that had no plug-in, by sending its empty list of instances back.

Simple DNS Plus 8.0 and later.

=head2 plugin_state

  my $state = $dns->plugin_state('0f8fad5b-d9cb-469f-a165-70867728950e');

What an instance of a plug-in has to say of its own state, as the text the server
answers with. The instance is named by its ID, which is a GUID, as L</plugins> lists it.

Dies with a L<SimpleDNSPlus::Error::HTTP> whose status is 404 for an instance that is not
there, which is all that was seen of this request: see L</plugins>.

Simple DNS Plus 8.0 and later.

=head1 HOW VALUES ARE SENT

The API v. 2 has its settings in JSON, where true is not C<1> and the text C<"53"> is not
the number C<53>. This module gives C<1> and C<0> for true and false, as everywhere else,
and takes them back: before a change is sent, each value is written in the type of the
value that the server has in the same place.

=over

=item *

Where the server has true or false, any plain value is sent as one of them, as Perl takes
it for true or false.

=item *

Where it has a number, a value that reads as a number is sent as one, also when it is a
text such as C<'53'>.

=item *

Where it has a text, a plain value is sent as a text.

=item *

Where it has a list or a hash, the same is expected, and what is in it is treated in the
same way: an item of a list like the first item of the server's list, a value of a hash
like the server's value of the same key.

=item *

Where the server has nothing to compare with, such as an empty list or a key it does not
have, the value is sent as it is given. C<JSON::PP::true> and C<JSON::PP::false> say true
and false there.

=back

A value of another kind than the server's is refused with a
L<SimpleDNSPlus::Error::Invalid> that names the setting, and nothing is sent: a text
where the server has a number, one value where it has a list, no value at all. What a
server does with a value of the wrong type is not known for every setting, and the module
does not find out on yours. L<SimpleDNSPlus::Settings> is where this is done.

=head1 WHAT A CHANGE SENDS

Each of the three changes first reads what the server has, for the names and the types
above. C<set_options> then sends the changes alone, which the server merges into its
options. C<set_ip_block> and C<set_plugins> send everything back with the changes made,
since the server replaces those settings whole; what a later version may add to them goes
back as it came.

So these two are not atomic: something else that changes the same settings between the
reading and the writing has its change undone. Do not change them from two places at
once.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
