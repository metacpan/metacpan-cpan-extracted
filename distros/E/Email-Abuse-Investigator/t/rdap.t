#!/usr/bin/env perl
#
# The RDAP answer is JSON whose first "name" is the network name, not the
# owner's company.  These tests use the shapes ARIN and RIPE really send, so
# the organisation and the abuse desk come from the entities, and no network
# call is made.

use strict;
use warnings;

use Test::Most;
use Test::Needs;

use Email::Abuse::Investigator;
use Email::Abuse::Investigator::Whois;

test_needs 'LWP::UserAgent';

{
	package t::RDAPResponse;

	sub new {
		my ($class, $body, $ok) = @_;
		return bless { 'body' => $body, 'ok' => $ok }, $class;
	}
	sub is_success      { $_[0]->{'ok'} }
	sub decoded_content { $_[0]->{'body'} }

	package t::RDAPUA;

	sub new {
		my ($class, $body, $ok) = @_;
		return bless { 'body' => $body, 'ok' => $ok // 1, 'url' => '' }, $class;
	}
	sub get {
		my ($self, $url) = @_;
		$self->{'url'} = $url;
		return t::RDAPResponse->new($self->{'body'}, $self->{'ok'});
	}
	sub url { $_[0]->{'url'} }
}

sub rdap_lookup
{
	my ($body, $ok) = @_;

	my $analyser = Email::Abuse::Investigator->new(timeout => 1);
	$analyser->{ua} = t::RDAPUA->new($body, $ok);

	return $analyser->_rdap_lookup('113.30.191.115');
}

# RIPE's answer for 113.30.191.115: the registrant is a maintainer object, and
# the company and the abuse address are on the role objects.
my $RIPE_CLOUDWEBMANAGE = <<'JSON';
{
  "handle" : "113.30.191.0 - 113.30.191.255",
  "name" : "CLOUDWEBMANAGE-EU-FR",
  "country" : "DE",
  "entities" : [ {
    "handle" : "CloudWebManage-MNT",
    "roles" : [ "registrant" ],
    "vcardArray" : [ "vcard", [ [ "version", { }, "text", "4.0" ],
      [ "fn", { }, "text", "CloudWebManage-MNT" ],
      [ "kind", { }, "text", "individual" ] ] ]
  }, {
    "handle" : "CWM7-RIPE",
    "roles" : [ "administrative", "technical" ],
    "vcardArray" : [ "vcard", [ [ "version", { }, "text", "4.0" ],
      [ "fn", { }, "text", "Cloud Web Manage" ],
      [ "kind", { }, "text", "group" ],
      [ "email", { "type" : "abuse" }, "text", "abuse@cloudwm.com" ] ] ]
  }, {
    "handle" : "CWM7-RIPE",
    "roles" : [ "abuse" ],
    "vcardArray" : [ "vcard", [ [ "version", { }, "text", "4.0" ],
      [ "fn", { }, "text", "Cloud Web Manage" ],
      [ "kind", { }, "text", "group" ],
      [ "email", { "type" : "abuse" }, "text", "abuse@cloudwm.com" ] ] ]
  } ]
}
JSON

# ARIN's answer for 144.202.73.92: the abuse contact is nested inside the
# registrant entity.
my $ARIN_VULTR = <<'JSON';
{
  "handle" : "NET-144-202-72-0-1",
  "name" : "NET-144-202-72-0-23",
  "entities" : [ {
    "handle" : "VHL-104",
    "roles" : [ "registrant" ],
    "vcardArray" : [ "vcard", [ [ "version", { }, "text", "4.0" ],
      [ "fn", { }, "text", "Vultr Holdings, LLC" ],
      [ "kind", { }, "text", "org" ] ] ],
    "entities" : [ {
      "handle" : "VULTR-ARIN",
      "roles" : [ "abuse", "administrative", "technical" ],
      "vcardArray" : [ "vcard", [ [ "version", { }, "text", "4.0" ],
        [ "fn", { }, "text", "Vultr Abuse" ],
        [ "org", { }, "text", "Vultr.com" ],
        [ "kind", { }, "text", "group" ],
        [ "email", { }, "text", "abuse@vultr.com" ] ] ]
    } ]
  } ]
}
JSON

# ARIN's answer for 135.148.100.76.
my $ARIN_OVH_US = <<'JSON';
{
  "handle" : "NET-135-148-100-0-1",
  "name" : "SD-VIN",
  "entities" : [ {
    "handle" : "OUL-16",
    "roles" : [ "registrant" ],
    "vcardArray" : [ "vcard", [ [ "version", { }, "text", "4.0" ],
      [ "fn", { }, "text", "OVH US LLC" ],
      [ "kind", { }, "text", "org" ] ] ],
    "entities" : [ {
      "handle" : "ABUSE8550-ARIN",
      "roles" : [ "abuse" ],
      "vcardArray" : [ "vcard", [ [ "version", { }, "text", "4.0" ],
        [ "fn", { }, "text", "ABUSE" ],
        [ "org", { }, "text", "OVH US LLC" ],
        [ "kind", { }, "text", "group" ],
        [ "email", { }, "text", "abuse@ovh.us" ] ] ]
    } ]
  } ]
}
JSON

subtest 'a RIPE answer gives the company, not the network name' => sub {
	my $r = rdap_lookup($RIPE_CLOUDWEBMANAGE);

	is($r->{org}, 'Cloud Web Manage', 'the role object names the company');
	is($r->{abuse}, 'abuse@cloudwm.com', 'and gives the abuse desk');
	is($r->{country}, 'DE', 'the country is kept');
	is($r->{handle}, '113.30.191.0 - 113.30.191.255', 'the handle is kept');
	unlike($r->{org}, qr/CLOUDWEBMANAGE-EU-FR/, 'the network name is not the company');
};

subtest 'an ARIN answer gives the registrant company and nested abuse desk' => sub {
	my $r = rdap_lookup($ARIN_VULTR);

	is($r->{org}, 'Vultr Holdings, LLC', 'the registrant is the company');
	is($r->{abuse}, 'abuse@vultr.com', 'the nested abuse entity gives the desk');
	unlike($r->{org}, qr/NET-144-202-72-0-23/, 'the network name is not the company');
};

subtest 'an ARIN answer for OVH US gives its own abuse address' => sub {
	my $r = rdap_lookup($ARIN_OVH_US);

	is($r->{org}, 'OVH US LLC', 'the registrant is the company');
	is($r->{abuse}, 'abuse@ovh.us', 'the abuse entity gives the US desk');
	unlike($r->{org}, qr/SD-VIN/, 'the network name is not the company');
};

subtest 'an email marked abuse outside the abuse role is still used' => sub {
	my $answer = <<'JSON';
{
  "name" : "NET-EXAMPLE",
  "entities" : [ {
    "roles" : [ "technical" ],
    "vcardArray" : [ "vcard", [ [ "version", { }, "text", "4.0" ],
      [ "fn", { }, "text", "Tech Person" ],
      [ "kind", { }, "text", "individual" ],
      [ "email", { "type" : [ "work", "abuse" ] }, "text", "abuse@example.org" ] ] ]
  } ]
}
JSON

	my $r = rdap_lookup($answer);

	is($r->{abuse}, 'abuse@example.org', 'the email with type abuse is the desk');
	is($r->{org}, 'NET-EXAMPLE', 'with no company in a vCard, the answer name is kept');
};

subtest 'a bad or failed RDAP answer gives nothing' => sub {
	is_deeply(rdap_lookup('not json'), {}, 'invalid JSON gives nothing');
	is_deeply(rdap_lookup($ARIN_OVH_US, 0), {}, 'a failed response gives nothing');
};

subtest 'lookup_ip uses the parsed RDAP answer without a WHOIS fallback' => sub {
	my $whois = Email::Abuse::Investigator::Whois->new(timeout => 1);
	$whois->{ua} = t::RDAPUA->new($ARIN_OVH_US);

	local *Email::Abuse::Investigator::_reverse_dns = sub { return '' };
	local *Email::Abuse::Investigator::_raw_whois = sub { die "raw WHOIS was called\n" };

	my $found = $whois->lookup_ip('135.148.100.76');

	is($found->{org}, 'OVH US LLC', 'the company comes from RDAP');
	is($found->{abuse}, 'abuse@ovh.us', 'the abuse desk comes from RDAP');
};

done_testing();
