package Web::VWF::Display::index;

# Display the index page.
# Certain variables are available to all templates,
# such as the stuff in the configuration file

use strict;
use warnings;

use version; our $VERSION = version->declare('0.004.3');

use Carp;
use Web::VWF::Display;
use Web::VWF::Utils qw(create_disc_cache);
use Web::VWF::Mail;
use String::Random;

our @ISA = ('Web::VWF::Display');

sub html {
	my $self = shift;
	my %args = (ref($_[0]) eq 'HASH') ? %{$_[0]} : @_;

	my $info = $self->{_info};
	croak('Missing _info in object') unless $info;

	# Define allowed parameters (use state to avoid redeclaring in subsequent calls)
	# state $allowed = {
	my $allow = {
		'person' => undef,
		'action' => 'login',
		'name' => undef,
		'page' => 'index',
		'password' => undef,
		'lang' => qr/^[A-Z]{2}$/i,
		'lint_content' => qr/^\d$/,
	};

	my $config = $args{'config'};
	my $logger = $args{'logger'};
	my $params = $info->params({ allow => $allow });

	if(!defined($params)) {
		# No parameters to process: display the main index page
		return $self->SUPER::html();
	}

	# Parameters to exclude from further processing
	# my @exclude_keys = qw(page lint_content lang fbclid gclid);
	# local delete @params{@exclude_keys};
	delete local $params->{'page'};
	delete local $params->{'lint_content'};
	delete local $params->{'lang'};
	delete local $params->{'fbclid'};
	delete local $params->{'gclid'};

	# Database handle.  A site without data files has none, and only the contact
	# form needs it.
	my $index = $args{'index'};

	# B::Lint reads `keys %{$params}` in scalar context as an implicit scalar
	# context for a hash - a false positive, since the dereference is exactly
	# what is meant - but CI runs B::Lint over every module and treats a finding
	# as a failure, so the list is taken into an array before it is counted.
	my @remaining = keys %{$params};
	if(!@remaining) {
		# No parameters to process: display the main index page
		# When the contacts were last changed, if there are any: the handle
		# opens its file only now, and dies if there is none
		my $updated = $index ? eval { $index->updated() } : undef;
		return $self->SUPER::html(defined($updated) ? (updated => $updated) : ());
	}

	my $cache;
	if(defined($params->{'action'})) {
		$self->{'logindata'} ||= create_disc_cache(config => $config, logger => $logger, namespace => 'logindata', root_dir => $args{'cachedir'});
		$cache = $self->{'logindata'};
		if($params->{'action'} eq 'login') {
			if((!defined($params->{'name'})) || !defined($params->{'password'})) {
				return $self->SUPER::html({ error => 'Fill in name and password' });
			}
			# FIXME - read from configuration file
			if(($params->{'name'} ne 'VWF') || ($params->{'password'} ne 'Password')) {
				return $self->SUPER::html({ error => 'Incorrect name or password' });
			}
			my $rand = String::Random->new();
			my $key;
			do {
				$key = $rand->randregex('\w\w\w\w\w\w\w\w');
			} while($cache->get($key));     # FIXME: race condition
			$self->set_cookie('session' => $key);
			$self->{'logindata'}->set('VWF', $key, '1 day');
			my $script_name = $info->script_name();
			return "Location: $script_name?page=admin";
		}
	}
	if(my $cookie = $info->get_cookie(cookie_name => 'session')) {
		# No action was given, so the session store may not be open yet
		$self->{'logindata'} ||= create_disc_cache(config => $config, logger => $logger, namespace => 'logindata', root_dir => $args{'cachedir'});
		if(my $key = $self->{'logindata'}->get('VWF')) {
			if($cookie eq $key) {
				my $script_name = $info->script_name();
				return "Location: $script_name?page=admin";
			}
			# A wrong cookie must not end the real session: anyone could
			# send one, and so log the administrator out at will
		}
		return $self->SUPER::html({ error => 'You need to login to access the admin screen' });
	}

	if(!defined($info->person())) {
		return $self->SUPER::html({ error => 'Who do you want to contact?' });
	}

	croak("Missing 'index' handle") unless($index);

	# Look in the index.db for the name given as the CGI argument and
	# find their e-mail address
	my $to = ($index->email({ entry => $info->person() }))[0];

	# Insert code here to error if $to isn't defined
	if(!defined($to)) {
		croak('No email entry assigned to ', $info->person());
	}

	# Rate limit for sending e-mails
	if(my $remote_addr = $ENV{'REMOTE_ADDR'}) {
		if(($self->{'mailfrom'}->{$remote_addr} // 0) >= 2) {
			$self->{_logger}->info("E-mail blocked to $to") if($self->{_logger});
			return $self->SUPER::html({ error => 'You have reached your limit for sendmail e-mails' });
		}
		$self->{'mailfrom'}->{$remote_addr}++;
	}

	# Send the email.  The sender is in the site's own domain because that is
	# the domain the configured key signs for: a From anywhere else would fail
	# DMARC alignment at the receiver even though the signature itself verified.
	my $from_email = 'webmaster@' . $info->domain_name();
	my $mailer = Web::VWF::Mail->new(
		from => $from_email,
		domain => $info->domain_name(),
		selector => $self->{_config}->{'DKIMSelector'},
		keyfile => $self->{_config}->{'DKIMKey'},
	);
	$mailer->print("To: $to\n",
		"From: $from_email\n",
		"Subject: VWF sending an e-mail\n\n",
		"Hello, world\n");

	if($mailer->close()) {
		if($self->{_logger}) {
			$self->{_logger}->trace("E-mail sent to $to");
		}

		# Render the response that the email has been sent
		return $self->SUPER::html({ action => 'sent', updated => $index->updated() });
	}
	return $self->SUPER::html({ error => "Can't send e-mail", updated => $index->updated() });
}

1;

=encoding utf8

=head1 NAME

Web::VWF::Display::index - The home page, with its contact form

=head1 VERSION

Version 0.004.3

=head1 DESCRIPTION

With no parameters it shows the F<index.tmpl> template.  With C<?person=NAME>
it looks the address of C<NAME> up in the C<index> database (see
L<Web::VWF::Data::index>) and sends a message there with L<Web::VWF::Mail>,
signed with DKIM if the site has a key.  Each client address may send two
messages in the life of the worker.

C<action=login> with C<name> and C<password> starts an administrator session
(a cookie, kept in the C<logindata> cache for a day) and redirects to
C<?page=admin>.  B<That login is a placeholder>: the credentials are fixed in
the code and it must be replaced before a site relies on it.

=head1 METHODS

=head2 html

Takes C<config>, C<logger>, C<cachedir> and the C<index> data handle, which
L<Web::VWF> passes to every page.  Croaks without C<_info>, when asked to
contact someone without the C<index> handle, or when the person named has no
address.  The page itself needs no data.  Returns the HTML, or a string
starting C<Location:> for a redirect.

=head3 API SPECIFICATION

=head4 INPUT

	{
		index => { type => 'object', optional => 1 },
		config => { type => 'object', optional => 1 },
		logger => { type => 'object', optional => 1 },
		cachedir => { type => 'string', optional => 1 },
	}

and the CGI parameters C<person>, C<action>, C<name>, C<password>, C<page>,
C<lang> and C<lint_content>.

=head4 OUTPUT

	{ type => 'string' }

=head1 AUTHOR

Nigel Horne, C<< <njh at nigelhorne.com> >>

=head1 LICENCE AND COPYRIGHT

Copyright 2010-2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.

=cut
