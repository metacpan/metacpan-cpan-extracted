# Geometry validation for the Fractal Numerical Algorithm (FNA) by Mario Rossano (Anak).
# Copyright (C) 2009 Mario Rossano. CC BY-NC-SA 2.5 Italy.
# https://creativecommons.org/licenses/by-nc-sa/2.5/it/

package Crypt::FNA::Validation;

	use strict;
	use warnings;
	our $VERSION =  '0.02';

	my $fna_default_values= (
		{
			r => 7,
			angle => [0,60,-60,0],
			square => 4096,
			background => [255,255,255],
			foreground => [0,0,0],
			magic => 3,
			zoom => 2,
			salted => 'false',
		}
	);
	
	sub new {
		my $class = shift;
		my $init  = shift;
		my $self={};

		bless $self,$class;
		
		$self->intercept($init->{intercept});

		return $self	
	}
	
	sub intercept {
		my $self=shift;
		if (@_) {
			$self->{intercept}=shift
		}
		return $self->{intercept}
	}

	sub method_new_fna {
		my $self=shift;
		my @error_messages="";
		@{$self->intercept->{message}}=();
		
		$self->intercept->{r}.="";
		if ($self->intercept->r eq "" | $self->intercept->r eq "0") {
			$self->intercept->{r}=$fna_default_values->{r}
		} else {
			if ($self->intercept->r=~/[^0-9.]/) {
				push(@error_messages,0);
				$self->intercept->{r}=$fna_default_values->{r}
			} 
		}

		if (!$self->intercept->angle) {
			@{$self->intercept->{angle}}=@{$fna_default_values->{angle}}
		} else {
			for (my $k=0;$k<scalar(@{$self->intercept->angle});$k++) {
				if (${$self->intercept->angle}[$k]=~/[^0-9.+-]/) {
					push(@error_messages,5);
					@{$self->intercept->angle}=@{$fna_default_values->{angle}};
					last
				}
			}
		}

		$self->intercept->{square}.="";
		if ($self->intercept->square eq "" | $self->intercept->square eq "0") {
			$self->intercept->{square}=$fna_default_values->{square}
		} else {
			if ($self->intercept->square=~/[^0-9.]/) {
				push(@error_messages,2);
				$self->intercept->{square}=$fna_default_values->{square}
			}
		}

		if (!$self->intercept->background) {
			@{$self->intercept->{background}}=@{$fna_default_values->{background}}
		} else {
			 if (scalar(@{$self->intercept->background})>3) {
				push(@error_messages,13);
				@{$self->intercept->background}=@{$fna_default_values->{background}}
			 } else {
				for (my $k=0;$k<scalar(@{$self->intercept->background});$k++) {
					if (${$self->intercept->background}[$k]=~/[^0-9]/) {
						push(@error_messages,12);
						@{$self->intercept->background}=@{$fna_default_values->{background}}
					} else {
						if (${$self->intercept->background}[$k]>255) {
							push(@error_messages,13);
							@{$self->intercept->background}=@{$fna_default_values->{background}}
						}
					}
				}
			}
		}

		if (!$self->intercept->foreground) {
			@{$self->intercept->{foreground}}=@{$fna_default_values->{foreground}}
		} else {
			if (scalar(@{$self->intercept->foreground})>3) {
				push(@error_messages,15);
				@{$self->intercept->foreground}=@{$fna_default_values->{foreground}}
			} else {
				for (my $k=0;$k<scalar(@{$self->intercept->foreground});$k++) {
					if (${$self->intercept->foreground}[$k]=~/[^0-9]/) {
						push(@error_messages,14);
						@{$self->intercept->foreground}=@{$fna_default_values->{foreground}}
					} else {
						if (${$self->intercept->foreground}[$k]>255) {
							push(@error_messages,15);
							@{$self->intercept->foreground}=@{$fna_default_values->{foreground}}
						}
					}
				}
			}
		}

		$self->intercept->{magic}.="";
		if ($self->intercept->magic eq "") {
			$self->intercept->{magic}=$fna_default_values->{magic}
		} else {
			if (!($self->intercept->magic=~/^[0-9]$/)) {
				push(@error_messages,20);
				$self->intercept->{magic}=$fna_default_values->{magic}
			}
		}

		$self->intercept->{salted}.="";
		if ($self->intercept->salted eq "") {
			$self->intercept->{salted}=$fna_default_values->{salted}
		} else {
			if (!($self->intercept->salted=~/^(true|false)$/i)) {
				push(@error_messages,21);
				$self->intercept->{salted}=$fna_default_values->{salted}
			}
		}
		
		@{$self->intercept->message}=@error_messages;
		@error_messages="";
		return @{$self->intercept->message}
	}

	sub param_zoom_fna {
		my $self=shift;

		if (${$self->intercept}[0] =~ /[^0-9.]/) {
			push(@{$self->intercept->[1]->{message}},18);
			${$self->intercept}[0]=$fna_default_values->{zoom}
   		}
  		return (${$self->intercept}[0],@{@{$self->intercept}[1]->{message}})
		
	}

	sub open_file {
		my $self=shift;
		
		push(@{$self->intercept->[1]->{message}},${$self->intercept}[0]);
		return @{@{$self->intercept}[1]->{message}}
	}
1;

=encoding utf8

=head1 NAME

Crypt::FNA::Validation - Validate historical Crypt::FNA geometry settings

=head1 VERSION

0.02

=head1 DESCRIPTION

L<Crypt::FNA> uses this helper to check constructor settings and drawing
parameters. Validation can substitute a default value and append a numeric
diagnostic to the FNA object's C<message> array. Applications normally
access the results through the FNA object.

=head1 METHODS

=head2 new

    my $validator = Crypt::FNA::Validation->new({ intercept => $target });

Creates a validator holding the object or argument list to inspect.

=head2 intercept

Reads or replaces the validation target.

=head2 method_new_fna

Checks the historical FNA constructor settings, applies defaults and stores
the diagnostics in the target object's C<message> array.

=head2 param_zoom_fna

Checks the zoom argument supplied for drawing. Returns the zoom value
followed by the target object's diagnostics.

=head2 open_file

Appends the supplied file-operation diagnostic to the target object's
C<message> array and returns its contents.

=head1 AUTHOR AND SUPPORT

Mario Rossano (Anak), C<software@netlogica.it>.

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2009 Mario Rossano. Distributed under the Creative Commons
Attribution-NonCommercial-ShareAlike 2.5 Italy license. For permissions
beyond its scope, contact C<software@netlogicalab.com>.
L<https://creativecommons.org/licenses/by-nc-sa/2.5/it/>.

=cut
