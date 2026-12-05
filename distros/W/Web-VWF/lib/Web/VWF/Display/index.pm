package Web::VWF::Display::index;

# Display the index page.
# Certain variables are available to all templates,
# such as the stuff in the configuration file

use strict;
use warnings;

use version; our $VERSION = version->declare('0.005.0');

use Carp;
use Web::VWF::Display;
use Web::VWF::Mail;

our @ISA = ('Web::VWF::Display');

# How many messages each client address has sent.  A new page object is made for
# every request, so the count must outlive the object or it never limits anyone.
my %mailfrom;

sub html {
	my $self = shift;
	my %args = (ref($_[0]) eq 'HASH') ? %{$_[0]} : @_;

	my $info = $self->{_info};
	croak('Missing _info in object') unless $info;

	# Define allowed parameters (use state to avoid redeclaring in subsequent calls)
	# state $allowed = {
	my $allow = {
		'person' => undef,
		'page' => 'index',
		'lang' => qr/^[A-Z]{2}$/i,
		'lint_content' => qr/^\d$/,
		'csrf_token' => qr/\A[0-9a-f:]+\z/,
	};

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
	my $csrf_token = $params->{'csrf_token'};
	delete local $params->{'csrf_token'};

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

	if(!defined($info->person())) {
		return $self->SUPER::html({ error => 'Who do you want to contact?' });
	}

	# Mail is only sent for a form that this site gave this visitor, or any web
	# page could make its readers' browsers send it.  Checked before the name is
	# looked up, so that nothing is learnt about who exists.
	if((($ENV{'REQUEST_METHOD'} // '') ne 'POST') || !$self->csrf_valid($csrf_token)) {
		return $self->SUPER::html({ error => 'Please use the contact form to send your message' });
	}

	croak("Missing 'index' handle") unless($index);

	# Look in the index.db for the name given as the CGI argument and
	# find their e-mail address
	my $to = ($index->email({ entry => $info->person() }))[0];

	# A mistyped name is the visitor's mistake, to be told to them: a page that
	# dies is sent as an empty one
	if(!defined($to)) {
		$self->{_logger}->notice('No email entry assigned to ', $info->person()) if($self->{_logger});
		return $self->SUPER::html({ error => "I don't know who that is" });
	}

	# Rate limit for sending e-mails
	if(my $remote_addr = $ENV{'REMOTE_ADDR'}) {
		if(($mailfrom{$remote_addr} // 0) >= 2) {
			$self->{_logger}->info("E-mail blocked to $to") if($self->{_logger});
			return $self->SUPER::html({ error => 'You have reached your limit for sendmail e-mails' });
		}
		$mailfrom{$remote_addr}++;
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

Version 0.005.0

=head1 SYNOPSIS

	# Reached as ?page=index
	my $page = Web::VWF::Display::index->new({ config => $config, info => $info, lingua => $lingua });
	print $page->as_string({ config => $config, index => $index }) if($page);

=head1 DESCRIPTION

With no parameters it shows the F<index.tmpl> template.  When a form is
C<POST>ed with a C<person> field it looks the address of that person up in the
C<index> database (see L<Web::VWF::Data::index>) and sends a message there with
L<Web::VWF::Mail>, signed with DKIM if the site has a key.  Each client address
may send two messages in the life of the worker.

The form must also send C<page=index> and the CSRF token, see
L<Web::VWF::Display/csrf_valid>.  A C<GET>, such as a link to C<?person=NAME>,
sends nothing and shows an error.  F<example/templates/web/Web/VWF/Display/index.tmpl>
has such a form.  Set C<security.csrf.secret>, or a form made by one worker is
refused by another.

=head1 METHODS

=head2 html

Takes the C<index> data handle, which L<Web::VWF> passes to every page.  Croaks without C<_info>, or when asked to
contact someone without the C<index> handle.  The page itself needs no data.
Returns the HTML, which has an C<error> when the person named has no address, the
message was not sent from the form, or the limit has been reached.

=head3 API SPECIFICATION

=head4 INPUT

	{
		index => { type => 'object', optional => 1 },
	}

and the CGI parameters C<person>, C<csrf_token>, C<page>, C<lang> and C<lint_content>.

=head4 OUTPUT

	{ type => 'string' }

=head1 LIMITATIONS

=over 4

=item * The message limit is per FastCGI worker and is forgotten when the worker
restarts.

=back

=head1 AUTHOR

Nigel Horne, C<< <njh at nigelhorne.com> >>

=head1 LICENCE AND COPYRIGHT

Copyright 2010-2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.

=cut
