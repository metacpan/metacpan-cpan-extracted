# Fractal Numerical Algorithm (FNA) by Mario Rossano (Anak).
# Copyright (C) 2009 Mario Rossano. CC BY-NC-SA 2.5 Italy.
# https://creativecommons.org/licenses/by-nc-sa/2.5/it/

package Crypt::FNA;

# caricamento lib
	use strict;
	use warnings;
	use Crypt::FNA::Validation;
# fine caricamento lib

our $VERSION =  '0.80';
#use constant PI => 3.141592;
use constant PI => 3.14159;
use constant doublePI => PI*2;
use constant float => 5;

# metodi ed attributi

	sub new {
		my $class = shift;
		my $init  = shift;
		my $self={};

		bless $self,$class;
		
		$self->r($init->{r});
		$self->angle($init->{angle});
		$self->square($init->{square});
		$self->background($init->{background});
		$self->foreground($init->{foreground});
		$self->magic($init->{magic});
		$self->message($init->{message});
		$self->salted($init->{salted});

		my $validate=Crypt::FNA::Validation->new({intercept => $self});
		$validate->method_new_fna($self);
		
		return $self	
	}
	
	sub r {
		my $self=shift;
		if (@_) {
			$self->{r}=shift
		}
		return $self->{r}
	}
	sub angle {
		my $self=shift;
		if (@_) {
			$self->{angle}=shift
		}
		return $self->{angle}
	}
	sub square {
		my $self=shift;
		if (@_) {
			$self->{square}=shift
		}
		return $self->{square}
	}
	sub background {
		my $self=shift;
		if (@_) {
			$self->{background}=shift
		}
		return $self->{background}
	}
	sub foreground {
		my $self=shift;
		if (@_) {
			$self->{foreground}=shift
		}
		return $self->{foreground}
	}
	sub magic {
		my $self=shift;
		if (@_) {
			$self->{magic}=shift
		}
		return $self->{magic}
	}
	sub message {
		my $self=shift;
		if (@_) {
			$self->{message}=shift
		}
		return $self->{message}
	}
	sub salted {
		my $self=shift;
		if (@_) {
			$self->{salted}=shift
		}
		return $self->{salted}
	}

	sub make_fract {
		my ($self,$png_filename,$zoom)=@_;

		(my $ro,my @initial_angle)=$self->set_starting_angle();
		(my $nx,my $ny,my $di)=$self->init_geometry($ro);

		my $load_this_package=eval("require GD::Simple;");
		$load_this_package.='';
		if ($load_this_package eq '') {
			push(@{$self->{message}},16);
			return
		}

		#controllo zoom, solo valori numerici e > 0
			my $validate=Crypt::FNA::Validation->new({intercept => [$zoom,$self]});
			($zoom,@{$self->message})=$validate->param_zoom_fna($self);
			$di=$di*$zoom if $zoom != 1;
		#fine controllo zoom

		my $img = GD::Simple->new($self->square,$self->square);
			$img->fgcolor(@{$self->background});	 			# foreground
			$img->bgcolor(@{$self->background}); 				# background
			$img->rectangle(0,0,$self->square,$self->square); 		# campisce il quadrato
			$img->fgcolor(@{$self->foreground}); 				# foreground

		$img->move($nx,$ny);

		for my $k(0..$ro**($self->r)-1) {
			${$self->angle}[$k]=$self->evaluate_this_angle($k,$ro) if ($k>=$ro && $k<$ro**($self->r-1));
			($nx,$ny)=$self->evaluate_this_coords($k,$zoom,$nx,$ny,$di,$ro);
			$img->lineTo($nx,$ny)
		}
		
		my $fh_pngfile;
		open $fh_pngfile,'>',$png_filename.'.png' or do {
			push(@{$self->{message}},11);
			return
		};
			binmode $fh_pngfile;
			print $fh_pngfile $img->png;
		close $fh_pngfile;
		@{$self->angle}=@initial_angle
	}

	sub encrypt_file {
		my ($self,$name_plain_file,$name_encrypted_file)=@_;

		(my $ro,my @initial_angle)=$self->set_starting_angle();
		(my $nx,my $ny,my $di)=$self->init_geometry($ro);
	 	
		$di+=$self->magic;
		$nx=$nx/$self->magic; # ascissa iniziale
		$ny=$ny/$self->magic; # ordinata iniziale;

		my ($this_byte,$byte_dec);
		my $byte_pos=0;

		my ($fh_plain,$fh_encrypted);
		open $fh_plain,'<',$name_plain_file or do {
			push(@{$self->{message}},7);
			return
		};
			binmode $fh_plain;
	
	 		# somma del valore dei bytes coinvolti: fornisce il numero dei vertici da calcolare
	 		# in modo da ottimizzare l'uso della ram
			my $limit=$self->calc_limit($fh_plain,$ro);

			open $fh_encrypted,'>',$name_encrypted_file or do {
				push(@{$self->{message}},8);
				return
			};
			
			# preporre $salt criptato al contenuto di $fh_plain e procedere normalmente
			# qui verifico se applicare il salt oppure no

				# qui calcolo il sale e lo cripto
				my $salt;
				
				if ($self->salted eq "true") {
					$salt=$self->make_salt;
				
					open my $fh_salt,"<",\$salt;
					#occorre aumentare il limit computando quello dei bytes del salt
						$limit+=$self->calc_limit($fh_salt,$ro);
						while (read($fh_salt,$this_byte,1)) {
							$byte_dec=unpack('C',$this_byte)+$self->magic+1;
							($nx,$ny,$byte_pos)=$self->crypt_fract($ro,1,$di,$nx,$ny,$byte_dec,$byte_pos,$limit);
							print $fh_encrypted $nx."\n".$ny."\n"
						}
					close $fh_salt
				}

				# qui processo il file in chiaro
				while (read($fh_plain,$this_byte,1)) {
					$byte_dec=unpack('C',$this_byte)+$self->magic+1;
					($nx,$ny,$byte_pos)=$self->crypt_fract($ro,1,$di,$nx,$ny,$byte_dec,$byte_pos,$limit);
					print $fh_encrypted $nx."\n".$ny."\n"
				}
			close ($fh_encrypted);
		close ($fh_plain);
		@{$self->angle}=@initial_angle
	}
	
	sub decrypt_file {
		my ($self,$name_encrypted_file,$name_decrypted_file)=@_;

		(my $ro,my @initial_angle)=$self->set_starting_angle();
		(my $nx,my $ny,my $di)=$self->init_geometry($ro);

		$di+=$self->magic;
		$nx=$nx/$self->magic; # ascissa iniziale
		$ny=$ny/$self->magic; # ordinata iniziale;

		my $from_vertex=0;
		my ($this_byte,$this_byte_dec,$this_vertex,$x_coord,$y_coord);

		my ($fh_encrypted,$fh_decrypted);
		open $fh_encrypted,'<',$name_encrypted_file or do {
			push(@{$self->{message}},9);
			return
		};

			# qui devo valutare il $limit ma non posso essere preciso come sulla cifratura
			# poiché non conosco a priori il valore dei bytes ma posso impostarne il limite
			# massimo, calcolando ogni byte a 256, dovrei comunque avere un risparmio
			# di ram nell'ordine del 50%
			# il numero di bytes da decodificare e' pari al numero di righe del file cifrato/2
			
			my ($bytes,$limit);		
			$bytes++ while <$fh_encrypted>;
			seek ($fh_encrypted,0,0);
			# qui moltiplico per 128 e non per 256 perche' le righe sono il doppio dei bytes
			my $exponent=log($bytes*128)/log($ro);
			$ro**$exponent>int($ro**$exponent) ? $limit=int($ro**$exponent) : $limit=$ro**($exponent-1);
		
			open $fh_decrypted,'>',$name_decrypted_file or do {
				push(@{$self->{message}},10);
				return
			};
				binmode $fh_decrypted;

				my $ignore_this_vertex if $self->salted eq "true";
				while (!eof($fh_encrypted)) {
					$x_coord=<$fh_encrypted>;$y_coord=<$fh_encrypted>;
					chop($x_coord,$y_coord);
					# ho usato chop perche' l'ultimo carattere e' certamente \n e chop e' piu' veloce di chomp

					for my $vertex($from_vertex..256+$from_vertex+$self->magic) {
						($nx,$ny,$this_vertex)=$self->crypt_fract($ro,1,$di,$nx,$ny,1,$vertex,$limit);
						if ($nx eq $x_coord && $ny eq $y_coord) {
						
							$this_byte_dec=$this_vertex-$from_vertex-$self->magic-1;
							$this_byte=pack('C',$this_byte_dec);
							
							if ($self->salted eq "true") {
								# se e' salato devo saltare i primi $magic**2 bytes
								$ignore_this_vertex++;
								if ($ignore_this_vertex>$self->magic**2) {
									print $fh_decrypted $this_byte;
								}
							} else {
								print $fh_decrypted $this_byte
							}
							
							#imposto il from per ripartire il ciclo for dal punto giusto alla prossima iterazione del while, quando ripartira' il for
							$from_vertex=$this_vertex;
							last
						}
					} # fine for
				} # fine ciclo while
			close $fh_decrypted;
		close $fh_encrypted;
		@{$self->angle}=@initial_angle
	}

	sub encrypt_scalar {
		my ($self,$scalar)=@_;

		# hack cripta stringa 
			my $fh_testo_chiaro;
			my $file_chiaro = '';
			open $fh_testo_chiaro, '>',\$file_chiaro or die "$_\n";
				print $fh_testo_chiaro $scalar;
			close $fh_testo_chiaro;

			my ($fh_file_criptato,$file_criptato);
			$self->encrypt_file(\$file_chiaro,\$file_criptato);
			open $fh_file_criptato,'<',\$file_criptato or die "$_\n";
				my @encrypted=<$fh_file_criptato>;
			close $fh_file_criptato;
			for (@encrypted) {chop($_)}
		# end		
		return (@encrypted)
	}

	sub decrypt_scalar {
		my ($self,@encrypted_scalar)=@_;

		# hack ricostruzione stringa 
			my ($fh_testo_criptato,$file_criptato);
			open $fh_testo_criptato, '>',\$file_criptato or die "$_\n";
				for (@encrypted_scalar) {print $fh_testo_criptato $_."\n"}
			close $fh_testo_criptato;

			my ($fh_testo_decriptato,$stringa_decriptata);
			$self->decrypt_file(\$file_criptato,\$stringa_decriptata);
		# end
		return ($stringa_decriptata)
	}
	
	sub mac_scalar {
		my ($self,$scalar)=@_;
		
		my $salted_status=$self->salted;
		$self->{salted}='false'; # non posso fare mac con salatura, non ha senso!

		my @encrypted=$self->encrypt_scalar($scalar);
		my $mac=join('',splice(@encrypted,-2));
		$mac =~ s/\.//g;
		
		$self->{salted}=$salted_status;

		return $mac;
	}
	
	sub mac {
		my ($self,$name_plain_file)=@_;
		
		my $salted_status=$self->salted;
		$self->{salted}='false'; # non posso fare mac con salatura, non ha senso!
		
		my $can_use_Tie_File = eval 'use Tie::File; 1';
		
		if ($can_use_Tie_File) {

			my $name_encrypted_file=$name_plain_file.'fna';
			$self->encrypt_file($name_plain_file, $name_encrypted_file);

			my $fh_encrypted;
			open $fh_encrypted,'<',$name_encrypted_file or do {
				push(@{$self->{message}},23);
				$self->salted=$salted_status;
				return
			};
			binmode $fh_encrypted;
			
			my @encrypted_file;
			tie @encrypted_file, 'Tie::File', $fh_encrypted;
				my $n_recs=@encrypted_file;
				my $mac=$encrypted_file[$n_recs-1].$encrypted_file[$n_recs-2];
				$mac =~ s/(\.|-)//g;
			untie @encrypted_file;
			close $fh_encrypted;
			unlink $name_encrypted_file;
			
			$self->{salted}=$salted_status;
			return($mac)
		} else {
			push(@{$self->{message}},22);
			$self->{salted}=$salted_status;
			return
		}
	}

	sub crypt_fract {
		my ($self,$ro,$zoom,$di,$nx,$ny,$value_dec,$pos,$limit)=@_;
		for ($pos..$pos+$value_dec-1) {
			${$self->angle}[$_]=$self->evaluate_this_angle($_,$ro) if $pos<$limit; #$k>=$ro && 
			($nx,$ny)=$self->evaluate_this_coords($_,$zoom,$nx,$ny,$di,$ro)
		}
		return($nx,$ny,$pos+$value_dec)
	}

	# fine metodi e proprieta' oggetto

	# subroutine di servizio

	sub set_starting_angle {
		my $self=shift;
		my $ro=scalar(@{$self->angle});
		
		push(my @initial_angle,@{$self->angle});
		
		#conversione in radianti
		for (0..$ro-1) {${$self->angle}[$_]=${$self->angle}[$_]*PI/180}
		
		return ($ro,@initial_angle)
	}

	sub init_geometry {
		my ($self,$ro)=@_;
		
		my $di=int(($self->square/$ro**$self->r)*10000)/5000; # lunghezza di un segmento di curva frattale
		$di=$di+1 if $di<1;
		my $nx=$self->square/2; # ascissa iniziale
		my $ny=$self->square/2; # ordinata iniziale
		return ($nx,$ny,$di)
	}

	sub make_salt {
		my $self=shift;
		my $digits = $self->magic ** 2;
		my $salt = '';
		while (length($salt) < $digits) {
			my $bytes = Crypt::FNA::Exchange::_random_bytes($digits-length($salt));
			for my $byte (unpack('C*',$bytes)) {
				$salt .= $byte % 10 if $byte < 250;
			}
		}
		return $salt;
	}
	
	sub calc_limit {
		my ($self,$fh_plain,$ro)=@_;
		my ($bytes,$this_byte);
		while (!eof($fh_plain)) {
			read($fh_plain,$this_byte,1);
			$bytes+=unpack('C',$this_byte)+$self->magic+1
		}
		seek $fh_plain,0,0; # riporto il puntatore all'inizio per la successiva scansione
		my $exponent=log($bytes)/log($ro);

		my $limit;
		$ro**$exponent>int($ro**$exponent) ? $limit=int($ro**$exponent) : $limit=$ro**($exponent-1);
		return $limit
	}
	
	# functions calcolo angoli e coordinate
	
	sub evaluate_this_angle {
		my ($self,$k,$ro)=@_;
		return mod(${$self->angle}[g($k,$ro)]+${$self->angle}[p($k,$ro)]);
	}

	sub evaluate_this_coords {
		my ($self,$k,$zoom,$nx,$ny,$di,$ro)=@_;

		$nx=$nx-$di*cos(${$self->angle}[g($k,$ro)]+${$self->angle}[p($k,$ro)]);
		$ny=$ny-$di*sin(${$self->angle}[g($k,$ro)]+${$self->angle}[p($k,$ro)]);

		return (round($nx,float),round($ny,float))
	}

	# fine function per identificazione direzioni genitore

 	# ramo di {F}
	sub g {
		my ($k,$ro)=@_;
		return int($k/$ro)
	}
 	
 	# posizione nel ramo
	sub p {
		my ($k,$ro)=@_;
		return $k-$ro*g($k,$ro)
	}

	# tronca alla n-esima cifra decimale (piu' veloce di sprintf)
	sub round {
		my ($number,$decimal)=@_;
		return int(10**$decimal*$number)/10**$decimal
	}
	
	# calcolo modulo su 2pi greco con troncamento per ridurre quantità di ram
	sub mod {
		my $quot = $_[0] / doublePI;
		return round(($quot - int($quot))*doublePI,float)
	}



# Authenticated ephemeral ML-KEM key establishment. The wire API takes octets.
sub start_exchange   { shift; return Crypt::FNA::Exchange::_start(@_) }
sub answer_exchange  { shift; return Crypt::FNA::Exchange::_answer(@_) }
sub finish_exchange  { shift; return Crypt::FNA::Exchange::_finish(@_) }
sub confirm_exchange { shift; return Crypt::FNA::Exchange::_confirm(@_) }
sub identity_hello   { shift; return Crypt::FNA::Exchange::_hello(@_) }
sub identity_fingerprint { shift; return Crypt::FNA::Exchange::_fingerprint_hello(@_) }

package Crypt::FNA::Exchange;

use strict;
use warnings;
use Carp qw(croak);
use Digest::SHA qw(sha256 sha384 hmac_sha256);
use File::Spec ();
use File::Temp ();
use IPC::Open3 ();
use Scalar::Util qw(blessed);

use constant DOMAIN => "Crypt::FNA/ML-KEM-768+ML-DSA-65/HKDF-SHA256/v2\0";
use constant TOFU_DOMAIN => "Crypt::FNA/ML-KEM-768+ML-DSA-65/HKDF-SHA256/TOFU/v3\0";
# Canonical DER SubjectPublicKeyInfo headers. Protocol messages carry raw keys.
use constant KEM_SPKI => pack('H*','308204b2300b0609608648016503040402038204a100');
use constant DSA_SPKI => pack('H*','308207b2300b0609608648016503040312038207a100');
use constant KEM_PUBLIC_BYTES => 1184;
use constant CAPSULE_BYTES    => 1088;
use constant DSA_PUBLIC_BYTES => 1952;
use constant SIGNATURE_BYTES  => 3309;
use constant OFFER_BODY_BYTES => 5 + 1 + 32 + KEM_PUBLIC_BYTES;
use constant REPLY_BODY_BYTES => 5 + 32 + CAPSULE_BYTES;

# Command arguments never contain key bytes, passphrases or the KEM secret.
# Input and output are bounded by supported key sizes. Diagnostics go to a
# separate descriptor and the child cannot prompt on the terminal.
sub _openssl {
    my ($input, @args) = @_;
    local $\;
    open my $errors, '>', File::Spec->devnull or croak "OpenSSL error stream: $!";
    my ($child_in, $child_out);
    my $pid = IPC::Open3::open3($child_in, $child_out, '>&'.fileno($errors), 'openssl', @args);
    binmode $child_in, ':raw';
    binmode $child_out, ':raw';
    local $SIG{PIPE} = 'IGNORE';
    my $sent = print {$child_in} $input;
    my $closed = close $child_in;
    local $/;
    my $result = <$child_out>;
    close $child_out;
    my $waited;
    do { $waited = waitpid($pid, 0) } while $waited == -1 && $!{EINTR};
    croak "OpenSSL $args[0] failed" unless $sent && $closed && $waited == $pid && $? == 0;
    return defined($result) ? $result : '';
}

sub _random_bytes {
    my ($count) = @_;
    return '' if $count == 0;
    my $bytes = _openssl('', 'rand', $count);
    croak 'Incomplete random draw' unless length($bytes) == $count;
    return $bytes;
}

# Only public keys, capsules, signatures or handshake data enter these files.
sub _public_file {
    my ($bytes) = @_;
    local $\;
    my $file = File::Temp->new(UNLINK => 1);
    binmode $file, ':raw';
    print {$file} $bytes or croak "Public temporary file: $!";
    $file->flush or croak "Public temporary file: $!";
    return $file;
}

sub _bytes {
    my ($value, $name) = @_;
    croak "Expected octets for $name" if !defined($value) || ref($value);
    utf8::downgrade($value, 1) or croak "Encode $name as octets first";
    return $value;
}

sub _path {
    my ($value) = @_;
    croak 'Expected a local identity key filename' unless defined($value) && !ref($value)
        && length($value) && $value !~ /[\x00\r\n]/ && -f $value;
    return File::Spec->rel2abs($value);
}

sub _local_identity {
    my ($options) = @_;
    my $local = _path($options->{private_key});
    my $pass = exists($options->{passphrase}) ? _bytes($options->{passphrase}, 'passphrase') : '';
    croak 'Invalid passphrase for OpenSSL stdin' if length($pass) > 1023 || $pass =~ /[\x00\r\n]/;
    my $password_line = "$pass\n";
    my $own_der = _openssl($password_line, 'pkey', '-in', $local, '-passin', 'stdin', '-pubout', '-outform', 'DER');
    return ($local, $password_line, _raw_public($own_der, DSA_SPKI, DSA_PUBLIC_BYTES, 'ML-DSA-65'));
}

sub _public_pem {
    my ($path) = @_;
    my $der = _openssl('', 'pkey', '-in', _path($path), '-pubin', '-pubout', '-outform', 'DER');
    return _raw_public($der, DSA_SPKI, DSA_PUBLIC_BYTES, 'ML-DSA-65');
}

sub _hello {
    my ($role, $options) = @_;
    croak 'identity_hello expects A or B and local identity options'
        unless @_ == 2 && defined($role) && ($role eq 'A' || $role eq 'B') && ref($options) eq 'HASH';
    for my $name (keys %$options) {
        croak "Unknown local identity option: $name" unless $name eq 'private_key' || $name eq 'passphrase';
    }
    my (undef, undef, $own) = _local_identity($options);
    return "FNI3$role" . $own;
}

sub _fingerprint {
    return 'SHA256:' . Digest::SHA::sha256_hex(DSA_SPKI . $_[0]);
}

sub _fingerprint_hello {
    croak 'identity_fingerprint expects one identity hello' unless @_ == 1;
    my $hello = _bytes($_[0], 'identity hello');
    croak 'Invalid identity hello' unless length($hello) == 5 + DSA_PUBLIC_BYTES && $hello =~ /\AFNI3[AB]/;
    return _fingerprint(substr($hello, 5));
}

sub _identity {
    my ($options, $initiator) = @_;
    croak 'Expected an options hash' unless ref($options) eq 'HASH';
    for my $name (keys %$options) {
        croak "Unknown exchange option: $name" unless $name eq 'private_key' || $name eq 'peer_public_key' || $name eq 'record_profile'
            || $name eq 'tofu' || $name eq 'passphrase' || ($initiator && $name eq 'directions');
    }
    croak 'Choose exactly one trust policy: peer_public_key or tofu'
        if exists($options->{tofu}) == exists($options->{peer_public_key});
    my ($local, $password_line, $own) = _local_identity($options);
    my ($peer, $trust);
    if (exists $options->{tofu}) {
        my $cfg = $options->{tofu};
        croak 'Expected a tofu options hash' unless ref($cfg) eq 'HASH';
        my $kind = $initiator ? 'FNI3A' : 'FNI3B';
        my $hello = _frame($cfg->{peer_hello}, $kind, 5 + DSA_PUBLIC_BYTES);
        $peer = substr($hello, 5);
        if (exists $cfg->{expected_public_key}) {
            my $expected = _public_pem($cfg->{expected_public_key});
            croak "Advertised identity differs from the configured public PEM: $cfg->{expected_public_key}\n"
                . 'Expected: ' . _fingerprint($expected) . "\nReceived: " . _fingerprint($peer) . "\n"
                unless $peer eq $expected;
        }
        require Crypt::FNA::Exchange::Trust;
        $trust = Crypt::FNA::Exchange::Trust->new($cfg, _fingerprint($peer));
    } else {
        $peer = _public_pem($options->{peer_public_key});
    }
    croak 'The two identities must be distinct' if $own eq $peer;
    return ($local, $password_line, $own, $peer, $trust);
}

sub _raw_public {
    my ($der,$header,$key_size,$algorithm) = @_;
    my $offset = length($header);
    croak "Expected a $algorithm public key" unless length($der) == $offset+$key_size
        && substr($der,0,$offset) eq $header;
    return substr($der,$offset);
}

sub _sign {
    my ($private_path, $password_line, $message) = @_;
    my $input = _public_file($message);
    my $sig = _openssl($password_line, 'pkeyutl', '-sign', '-rawin', '-inkey', $private_path,
                       '-passin', 'stdin', '-in', $input->filename);
    croak 'Unexpected ML-DSA-65 signature length' unless length($sig) == SIGNATURE_BYTES;
    return $sig;
}

sub _verify {
    my ($public, $message, $signature) = @_;
    my $key = _public_file(DSA_SPKI . $public);
    my $input = _public_file($message);
    my $sig = _public_file($signature);
    my $ok = eval {
        _openssl('', 'pkeyutl', '-verify', '-rawin', '-pubin', '-inkey', $key->filename,
                 '-keyform', 'DER', '-in', $input->filename, '-sigfile', $sig->filename);
        1;
    };
    croak 'Handshake signature verification failed' unless $ok;
}

sub _kem_keypair {
    my $private = _openssl('', 'genpkey', '-algorithm', 'ML-KEM-768', '-outform', 'DER');
    my $der = _openssl($private, 'pkey', '-inform', 'DER', '-pubout', '-outform', 'DER');
    return ($private, _raw_public($der,KEM_SPKI,KEM_PUBLIC_BYTES,'ML-KEM-768'));
}

sub _encapsulate {
    my ($public) = @_;
    my $der = KEM_SPKI . $public;
    _openssl($der, 'pkey', '-pubin', '-inform', 'DER', '-pubcheck', '-noout');
    my $peer = _public_file($der);
    my $capsule_file = _public_file('');
    my $secret = _openssl('', 'pkeyutl', '-encap', '-pubin', '-inkey', $peer->filename,
        '-keyform', 'DER', '-out', $capsule_file->filename, '-secret', '/dev/stdout');
    seek($capsule_file,0,0) or croak "Cannot read ML-KEM capsule: $!";
    local $/;
    my $capsule = <$capsule_file>;
    croak 'Incomplete ML-KEM capsule' unless defined($capsule) && length($capsule) == CAPSULE_BYTES;
    return ($secret,$capsule);
}

sub _decapsulate {
    my ($private,$capsule) = @_;
    my $input = _public_file($capsule);
    return _openssl($private, 'pkeyutl', '-decap', '-inkey', '/dev/stdin', '-keyform', 'DER',
        '-in', $input->filename, '-secret', '/dev/stdout');
}

# RFC 5869 Expand. Fixed protocol labels and the transcript separate key uses.
sub _expand {
    my ($prk, $transcript, $label, $length) = @_;
    croak 'HKDF size out of range' if $length > 255 * 32;
    my $info = DOMAIN . $label . "\0" . $transcript;
    my ($block,$out) = ('','');
    for my $index (1 .. int(($length+31)/32)) {
        $block = hmac_sha256($block . $info . chr($index), $prk);
        $out .= $block;
    }
    return substr($out,0,$length);
}

# Sample distinct directions on the grid selected by the signed profile.
sub _angles {
    my ($seed, $transcript, $rho, $hundredths) = @_;
    my $limit = $hundredths ? 36000 : 65520;
    my (@angles, %used);
    for my $page (0 .. 65535) {
        my $bytes = _expand($seed, $transcript, "angles/" . pack('n',$page), 64);
        for my $word (unpack('n*',$bytes)) {
            next if $word >= $limit;
            my $angle = $hundredths ? $word : $word % 360;
            next if $used{$angle};
            $used{$angle} = 1;
            push @angles, $hundredths ? $angle / 100 : $angle;
            return \@angles if @angles == $rho;
        }
    }
    croak 'Angle generation exhausted';
}

sub _count {
    my ($value) = @_;
    croak 'directions must be an integer from 4 through 32'
        unless defined($value) && !ref($value) && $value =~ /\A(?:[4-9]|[12][0-9]|3[0-2])\z/;
    return 0+$value;
}

sub _random_count {
    while (1) {
        my $byte = ord(_random_bytes(1));
        return 4 + $byte % 29 if $byte < 232;
    }
}

sub _auth_eq {
    my ($left,$right) = @_;
    return 0 unless length($left) == 32 && length($right) == 32;
    my $difference = 0;
    $difference |= $_ for unpack('C*', $left ^ $right);
    return $difference == 0;
}

sub _frame {
    my ($wire, $kind, $length) = @_;
    $wire = _bytes($wire,'handshake message');
    croak 'Invalid handshake message' unless length($wire) == $length && substr($wire,0,5) eq $kind;
    return $wire;
}

sub _pending {
    my ($state, $role) = @_;
    croak 'Invalid or consumed handshake state' unless blessed($state) && $state->isa('Crypt::FNA::Exchange::Pending')
        && defined($state->{role}) && $state->{role} eq $role;
}

# Both peers choose locally. The signed offer and the transcript cover the
# profile marker; a network message cannot switch to fixed directions.
sub _handshake_marker {
    my ($options) = @_;
    croak 'Expected an options hash' unless ref($options) eq 'HASH';
    my $profile = exists $options->{record_profile} ? $options->{record_profile} : 'path';
    if (defined($profile) && !ref($profile)) {
        return 'FNA5' if $profile eq 'path';
        return 'FNA4' if $profile eq 'ratchet';
        return 'FNA2' if $profile eq 'fixed';
    }
    croak 'record_profile must be path, ratchet or fixed';
}

sub _start {
    croak 'start_exchange expects one options hash' unless @_ == 1;
    my ($options) = @_;
    my $marker = _handshake_marker($options);
    my ($identity,$pass,$bob,$alice,$trust) = _identity($options,1);
    my $rho = exists($options->{directions}) ? _count($options->{directions}) : _random_count();
    my ($private,$public) = _kem_keypair();
    my $prefix = ($trust ? TOFU_DOMAIN : DOMAIN) . $bob . $alice;
    my $body = $marker . 'B' . chr($rho) . _random_bytes(32) . $public;
    my $offer = $body . _sign($identity,$pass,$prefix . "offer\0" . $body);
    my $state = bless {role=>'B', private=>$private, prefix=>$prefix, offer=>$offer, peer=>$alice, trust=>$trust},
        'Crypt::FNA::Exchange::Pending';
    return ($state,$offer);
}

sub _transcript {
    my ($prefix,$offer,$answer_body) = @_;
    return sha384($prefix . "transcript\0" . $offer . $answer_body);
}

sub _keys {
    my ($secret,$offer,$answer_body,$transcript,$role) = @_;
    croak 'Invalid ML-KEM shared secret length' unless length($secret) == 32;
    my $salt = sha256(substr($offer,6,32) . substr($answer_body,5,32));
    my $prk = hmac_sha256($secret, $salt);
    my $rho = ord(substr($offer,5,1));
    my $peer = $role eq 'B' ? 'A' : 'B';
    my $session = bless { count => $rho }, 'Crypt::FNA::Session';
    if (substr($offer,0,5) ne 'FNA2B') {
        my $v = substr($offer,3,1);
        $session->{send_chain} = _expand($prk,$transcript,"chain/v$v/$role",32);
        $session->{recv_chain} = _expand($prk,$transcript,"chain/v$v/$peer",32);
        if ($v eq '5') {
            require Crypt::FNA::Exchange::Path;
            $session->{path} = Crypt::FNA::Exchange::Path->new;
        }
    } else {
        my $seed = _expand($prk,$transcript,'FNA-direzioni-v2',32);
        $session->{angles} = _angles($seed,$transcript,$rho);
        $session->{send_key} = _expand($prk,$transcript,"record/$role",32);
        $session->{recv_key} = _expand($prk,$transcript,"record/$peer",32);
    }
    return ($session, _expand($prk,$transcript,'confirm/A',32), _expand($prk,$transcript,'confirm/B',32));
}

sub _answer {
    croak 'answer_exchange expects an offer and an options hash' unless @_ == 2;
    my ($offer,$options) = @_;
    my $marker = _handshake_marker($options);
    $offer = _frame($offer,$marker . 'B',OFFER_BODY_BYTES + SIGNATURE_BYTES);
    _count(ord(substr($offer,5,1)));
    my ($identity,$pass,$alice,$bob,$trust) = _identity($options,0);
    my $prefix = ($trust ? TOFU_DOMAIN : DOMAIN) . $bob . $alice;
    my $offer_body = substr($offer,0,OFFER_BODY_BYTES);
    _verify($bob, $prefix . "offer\0" . $offer_body, substr($offer,OFFER_BODY_BYTES));
    my ($secret,$capsule) = _encapsulate(substr($offer_body,-KEM_PUBLIC_BYTES));
    $trust->approve if $trust;
    my $body = $marker . 'A' . _random_bytes(32) . $capsule;
    my $transcript = _transcript($prefix,$offer,$body);
    my ($session,$ka,$kb) = _keys($secret,$offer,$body,$transcript,'A');
    my $tag = hmac_sha256($transcript,$ka);
    my $sig = _sign($identity,$pass,DOMAIN . "answer\0" . $transcript . $tag);
    my $reply = $body . $sig . $tag;
    my $state = bless {role=>'A', marker=>$marker, expected=>hmac_sha256($transcript,$kb), session=>$session, trust=>$trust},
        'Crypt::FNA::Exchange::Pending';
    return ($state,$reply);
}

sub _finish {
    croak 'finish_exchange expects a private state and an answer' unless @_ == 2;
    my ($state,$reply) = @_;
    _pending($state,'B');
    my $marker = substr($state->{offer},0,4);
    $reply = _frame($reply,$marker . 'A',REPLY_BODY_BYTES + SIGNATURE_BYTES + 32);
    my $body = substr($reply,0,REPLY_BODY_BYTES);
    my $offer = $state->{offer};
    my $transcript = _transcript($state->{prefix},$offer,$body);
    my $tag = substr($reply,-32);
    _verify($state->{peer},DOMAIN . "answer\0" . $transcript . $tag,
        substr($reply,REPLY_BODY_BYTES,SIGNATURE_BYTES));
    # A valid peer signature authorizes exactly one use of this ephemeral key.
    my $private = $state->{private};
    my $trust = $state->{trust};
    %$state = ();
    my $secret = _decapsulate($private,substr($body,-CAPSULE_BYTES));
    my ($session,$ka,$kb) = _keys($secret,$offer,$body,$transcript,'B');
    croak 'Alice key confirmation failed' unless _auth_eq($tag,hmac_sha256($transcript,$ka));
    if ($trust) {
        $trust->approve;
        $trust->commit;
    }
    return ($session,$marker . 'F' . hmac_sha256($transcript,$kb));
}

sub _confirm {
    croak 'confirm_exchange expects a private state and confirmation' unless @_ == 2;
    my ($state,$wire) = @_;
    _pending($state,'A');
    $wire = _frame($wire,$state->{marker} . 'F',37);
    croak 'Bob key confirmation failed' unless _auth_eq(substr($wire,5),$state->{expected});
    my $session = $state->{session};
    my $trust = $state->{trust};
    %$state = ();
    $trust->commit if $trust;
    return $session;
}

package Crypt::FNA::Session;

use strict;
use warnings;
use Carp qw(croak);
use Digest::SHA qw(hmac_sha256 sha256);

sub direction_count { return $_[0]->{count} }

# Each output has a distinct HMAC label. The session retains only the next
# chain key for this direction after a record has been sealed or verified.
sub _record_keys {
    my ($self,$side) = @_;
    return ($self->{$side . '_key'}, undef, undef) if exists $self->{angles};
    my $chain = $self->{$side . '_chain'};
    my $domain = $self->{path} ? 'FNA5' : 'FNA4';
    return (hmac_sha256("$domain/auth\0", $chain),
            hmac_sha256("$domain/angles\0", $chain),
            hmac_sha256("$domain/next\0", $chain));
}

sub _record_angles {
    my ($self,$seed,$header) = @_;
    return $self->{angles} if exists $self->{angles};
    return Crypt::FNA::Exchange::_angles($seed,$header,$self->{count},defined $self->{path});
}

# The geometry instance is private to one operation. All session messages have
# a 16-byte FNA salt (magic squared), even the empty message.
sub _geometry {
    my ($angles,$origin) = @_;
    my $class = $origin ? 'Crypt::FNA::Exchange::Path::Geometry' : 'Crypt::FNA::Exchange::Geometry';
    my $geometry = $class->new({
        r=>7, square=>4096, magic=>4, salted=>'true', angle=>[ @$angles ]
    });
    $geometry->{origin} = $origin if $origin;
    return $geometry;
}

sub seal_message {
    my ($self,$plain) = @_;
    local $/ = "\n";
    local $\;
    $plain = Crypt::FNA::Exchange::_bytes($plain,'plaintext');
    my ($key,$seed,$next_chain) = $self->_record_keys('send');
    my $path = $self->{path};
    my $origin = $path && $path->{send};
    my $payload = $path ? $path->wrap($plain) : $plain;
    my $marker = $path ? 'FNM3' : 'FNM2';
    # The cipher uses the first matching vertex. Only release a
    # record when that rule recovered every byte locally, including the salt.
    for my $attempt (0 .. 7) {
        my $header = defined($seed) ? $marker . chr($attempt) : 'FNAM1';
        my $angles = $self->_record_angles($seed,$header);
        my $encoder = _geometry($angles,$origin);
        my @coordinates = $encoder->encrypt_scalar($payload);
        croak 'FNA encryption failed' unless @coordinates == 2*(length($payload)+16);
        my $body = $header . join("\n",@coordinates) . "\n";
        my $decoded = _geometry($angles,$origin)->_recover(@coordinates);
        next unless defined($decoded) && $decoded eq $encoder->{record_salt} . $payload;
        my $check = hmac_sha256("plain\0" . sha256($body) . ($path ? $decoded : $plain),$key);
        my $wire = $body . $check . hmac_sha256("wire\0" . $body . $check,$key);
        $path->sent($decoded,@coordinates[-2,-1]) if $path;
        $self->{send_chain} = $next_chain if defined $next_chain;
        return $wire;
    }
    croak 'FNA could not produce an unambiguous record after eight fresh salts';
}

sub open_message {
    my ($self,$wire) = @_;
    local $/ = "\n";
    local $\;
    $wire = Crypt::FNA::Exchange::_bytes($wire,'record');
    my $header = substr($wire,0,5);
    my $path = $self->{path};
    my $marker = $path ? 'FNM3' : 'FNM2';
    croak 'Invalid FNA record' unless length($wire) >= 70 &&
        (exists($self->{angles}) ? $header eq 'FNAM1' : $header =~ /\A\Q$marker\E[\x00-\x07]\z/);
    my ($key,$seed,$next_chain) = $self->_record_keys('recv');
    my $authenticated = substr($wire,0,-32);
    my $tag = substr($wire,-32);
    croak 'FNA record authentication failed'
        unless Crypt::FNA::Exchange::_auth_eq($tag,hmac_sha256("wire\0" . $authenticated,$key));
    my $body = substr($authenticated,0,-32);
    my $text = substr($body,5);
    croak 'Invalid coordinates' unless substr($text,-1) eq "\n";
    chop $text;
    my @coordinates = split /\n/, $text, -1;
    croak 'Invalid coordinates' if @coordinates < 32 || @coordinates % 2;
    # Perl may stringify valid NV coordinates using scientific notation.
    for (@coordinates) {
        croak 'Invalid coordinate' unless /\A-?\d+(?:\.\d+)?(?:[Ee][+-]?\d+)?\z/;
    }
    my $angles = $self->_record_angles($seed,$header);
    my $decoded = _geometry($angles,$path && $path->{recv})->_recover(@coordinates);
    croak 'Incompatible FNA geometry' unless defined($decoded) && length($decoded) == @coordinates/2;
    my $plain = substr($decoded,16);
    my $check = hmac_sha256("plain\0" . sha256($body) . ($path ? $decoded : $plain),$key);
    croak 'Incompatible FNA plaintext' unless Crypt::FNA::Exchange::_auth_eq(substr($authenticated,-32),$check);
    $plain = $path->received($decoded,@coordinates[-2,-1]) if $path;
    $self->{recv_chain} = $next_chain if defined $next_chain;
    return $plain;
}

package Crypt::FNA::Exchange::Geometry;

use strict;
use warnings;
our @ISA = ('Crypt::FNA');

sub make_salt {
    my ($self) = @_;
    return $self->{record_salt} = Crypt::FNA::Exchange::_random_bytes(16);
}

# Caching is driven by the vertex index, independently of byte boundaries
# and message length. This also admits an empty payload before salting.
sub calc_limit { return 0 }

sub crypt_fract {
    my ($self,$rho,$zoom,$step,$x,$y,$count,$start) = @_;
    my $angles = $self->angle;
    for my $k ($start .. $start+$count-1) {
        if ($k < $rho) {
            $angles->[$k] = $self->evaluate_this_angle($k,$rho);
        } else {
            my $parent = int($k/$rho);
            $angles->[$parent] = $self->evaluate_this_angle($parent,$rho) if $parent >= @$angles;
        }
        ($x,$y) = $self->evaluate_this_coords($k,$zoom,$x,$y,$step,$rho);
    }
    return ($x,$y,$start+$count);
}

# Decrypt the entire FNA path first, so both the salt and length can
# be checked. This changes only the local decoder's prefix-discard setting.
sub _recover {
    my ($self,@coordinates) = @_;
    local $self->{salted} = 'false';
    return $self->decrypt_scalar(@coordinates);
}

package Crypt::FNA;

# end subroutine

1;

=encoding utf8

=head1 NAME

Crypt::FNA - Fractal Numerical Algorithm with authenticated post-quantum key exchange

=head1 VERSION

0.80

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Crypt::FNA 0.80;

    # Bob. Keep $pending_b locally and send $offer to Alice.
    my ($pending_b, $offer) = Crypt::FNA->start_exchange({
        private_key     => 'bob.pem',
        peer_public_key => 'alice.pub.pem',
        directions      => 16,
    });

    # Alice. Keep $pending_a locally and send $reply to Bob.
    my ($pending_a, $reply) = Crypt::FNA->answer_exchange($offer, {
        private_key     => 'alice.pem',
        peer_public_key => 'bob.pub.pem',
    });

    # Bob sends $finish to Alice before sending application records.
    my ($bob, $finish) = Crypt::FNA->finish_exchange($pending_b, $reply);
    my $alice = Crypt::FNA->confirm_exchange($pending_a, $finish);

    my $record = $bob->seal_message("Hello, Alice");
    my $plain  = $alice->open_message($record);  # "Hello, Alice"
    my $reply_record = $alice->seal_message("Hello, Bob");
    my $reply_plain  = $bob->open_message($reply_record);

=head1 DESCRIPTION

The symmetric Fractal Numerical Algorithm (FNA) encrypts messages and
binary files as coordinates. Each byte determines how many segments to
follow from the previous point. The ordered list of initial directions
determines the shape of the curve. The same geometry also provides file
and scalar digests through C<mac> and C<mac_scalar>. Applications using
the standalone C<new> interface supply their own directions.

The asymmetric, post-quantum part establishes a shared session secret.
Bob generates an ephemeral ML-KEM-768 key pair. Alice encapsulates a
secret to Bob's public key and sends him the capsule. Both peers sign
their handshake messages with persistent ML-DSA-65 identities and
contribute 32 bytes of fresh public salt each. They authenticate the peer
using a verified public PEM or trust on first use (TOFU).

Version 0.80 derives a fresh base on a 0.01-degree grid and continues
from the preceding vertex for each sender. Each message carries a fresh
16-byte salt, a variable-width random magic number, and an encrypted
request for the width to use in the peer's next reply. Alice and Bob
keep separate paths and key chains for the two sending directions.

=head1 HANDSHAKE CLASS METHODS

Pass each wire message as a complete byte string. The application
supplies transport and framing. Configure exactly one trust policy on
each side. C<peer_public_key> selects a verified public PEM and C<tofu>
selects trust on first use. Both peers must select the same trust policy
and record profile. A mismatch raises an exception during the handshake.

=head2 identity_hello

    my $hello = Crypt::FNA->identity_hello('B', { private_key => 'bob.pem' });

Takes a role (C<B> initiator or C<A> responder) and the local
C<private_key> plus optional C<passphrase>. Exports a 1,957-byte public
announcement. Bob sends his announcement, then Alice sends hers. The
announcement is public input to the subsequent signed exchange.

=head2 identity_fingerprint

    my $fingerprint = Crypt::FNA->identity_fingerprint($hello);

Returns C<SHA256:> followed by 64 lowercase hex digits, computed over
the canonical DER SubjectPublicKeyInfo for the ML-DSA-65 public key.
Both roles use the same fingerprint convention. A displayed fingerprint
can be checked with the owner over an independent authenticated channel.

=head2 start_exchange

    my ($pending_b, $offer) = Crypt::FNA->start_exchange(\%options);

Called by Bob in list context. Generates a fresh ML-KEM-768 key pair,
chooses the direction count and signs the offer with Bob's ML-DSA-65
private key. Send the 4,531-byte offer to Alice. The pending object holds
Bob's private exchange state.

=over 4

=item C<private_key>

Required. Local filename of the caller's ML-DSA-65 private key in PEM format.

=item C<peer_public_key>

For pre-provisioned sessions, supply the local filename of the expected
peer's verified ML-DSA-65 public key in PEM format. The two identities
must be distinct.

=item C<tofu>

For TOFU sessions, supply a hash reference. For example, after both
announcements have been exchanged Bob calls the following code. The
application implements C<ask_user> and returns true only on approval.

    my ($state, $offer) = Crypt::FNA->start_exchange({
        private_key => 'bob.pem',
        tofu => {
            directory    => "$ENV{HOME}/.fna-known-peers",
            peer_id      => 'out:alice-office',
            peer_hello   => $hello_received_from_alice,
            accept_first => \&ask_user,
        },
    });

Alice supplies her own contact ID, directory and the announcement from
Bob to C<answer_exchange>. C<peer_id> is a stable local name of 1 to
255 ASCII characters. It starts with a letter or digit and may also use
dot, underscore, colon, at sign, percent, square brackets and hyphen.
Use a distinct ID per expected contact and role. The local operator or
application selects the name independently of the remote announcement.

C<directory> is a private directory on a local POSIX filesystem that
supports hard links. Its parent must already exist and be controlled
by the local user. An absent directory is created with mode 0700.
C<accept_first> receives the contact ID and fingerprint after signature
verification. Without a callback, unknown keys are refused. Known keys
are compared on every handshake. A changed key raises an exception
without calling the callback. An optional C<expected_public_key> PEM
adds an exact-match constraint. Each new contact still requires explicit
approval, even when the presented key also matches a provisioned PEM.

=item C<passphrase>

Optional. Passphrase for the local private PEM, as a byte string of up to
1,023 bytes without a NUL, carriage return or newline. An unencrypted PEM
can be used without this option.

=item C<directions>

Optional for Bob. An integer from 4 through 32. Omitting it draws the
count uniformly from that interval. The signed offer discloses the count.
The peers derive the ordered, distinct angles locally. The default
profile samples hundredths of a degree.

=item C<record_profile>

Optional on both peers. C<path> is the 0.80 default. Select C<ratchet>
on a 0.80 endpoint to use the 0.75 record protocol with whole-degree
angles and an origin reset at each record. Select C<fixed> to reach a 0.74 peer,
or with a 0.72 peer using verified public PEMs. This uses the earlier
session-wide direction list and authentication keys. Both endpoints
choose the profile locally. An incompatible offer terminates the
handshake. Existing identity PEMs and TOFU pins work with all three profiles.

=back

=head2 answer_exchange

    my ($pending_a, $reply) = Crypt::FNA->answer_exchange($offer, \%options);

Called by Alice in list context. Accepts C<private_key>, either trust policy
and the optional C<record_profile> and C<passphrase>. Verifies Bob's signature, validates his
ephemeral public key, encapsulates a fresh shared secret and adds Alice's
salt, signature and key confirmation. Send the 4,466-byte reply to Bob.
Retain the pending object until Bob's final confirmation arrives.
With TOFU, Alice may ask for approval here and stores a new pin only in
C<confirm_exchange>.

=head2 finish_exchange

    my ($bob, $finish) = Crypt::FNA->finish_exchange($pending_b, $reply);

Called by Bob in list context. Verifies Alice's signature, decapsulates
the secret and checks her key confirmation. Returns Bob's session and a
37-byte final confirmation to send to Alice. Verifying a valid signature
consumes Bob's pending state even if the subsequent key confirmation
fails. Start a new exchange after such a failure.
With TOFU, Bob checks or enrolls Alice after verifying the signed reply
and its confirmation tag, before returning a usable session.

=head2 confirm_exchange

    my $alice = Crypt::FNA->confirm_exchange($pending_a, $finish);

Called by Alice. Verifies that Bob derived the expected confirmation key.
On success, consumes Alice's pending state and returns her session.
Only the handshake messages travel between the peers.

=head1 SESSION METHODS

C<finish_exchange> and C<confirm_exchange> return C<Crypt::FNA::Session>
objects. For textual data, encode to octets before sealing and decode
after opening, for example with L<Encode>.

=head2 Per-message directions and continuous paths

For the default profile, the signed offer, reply and final confirmation
start with C<FNA5B>, C<FNA5A> and C<FNA5F>. The trust-policy prefixes,
TOFU identity announcements, field sizes and key-confirmation rules are
the same as in 0.74. The offer marker is covered by Bob's signature.
Both the offer and the reply body are bound into the confirmed transcript.

The existing transcript-bound HKDF-SHA256 schedule derives two 32-byte
chain keys with the labels C<chain/v5/A> and C<chain/v5/B>, selected by
sender. For a chain key C<K>, each peer computes the following outputs.
C<\0> denotes one NUL byte and the first argument below is the HMAC key.

    auth_key   = HMAC-SHA256(K, "FNA5/auth\0")
    angle_seed = HMAC-SHA256(K, "FNA5/angles\0")
    next_chain = HMAC-SHA256(K, "FNA5/next\0")

The five-byte record header contains ASCII C<FNM3> and a one-byte
attempt number (0 through 7). To derive the angles, use the existing
HKDF-Expand routine with C<angle_seed> as the key. Its info is the v2
domain (including its trailing NUL), ASCII C<angles/>, the two-byte
big-endian page number starting at zero, one NUL byte and the five-byte
header. From each 64-byte page, read unsigned big-endian 16-bit words.
Keep words below 36000 and discard duplicates. Divide each accepted
integer by 100 to obtain degrees from 0.00 through 359.99, stopping at
the negotiated count. A base may contain both integer and fractional angles.

The set of possible lists for a given count is finite. Deriving a list
for every message does not guarantee global uniqueness.

Each direction starts at segment index 0 and coordinates (512, 512).
Record i+1 starts at the final index and coordinates of record i for
that sender. Its new base determines subsequent headings at those absolute
indices. Each protected octet b advances b+5 segments. After a successful
record, both peers add the sum of those steps to the index and retain the
last coordinate pair. Start a new session before exceeding index 2^48-1.
The index and coordinates continue across records, while the per-record
heading cache is discarded. Each direction can progress independently.

=head2 Encrypted magic length

The complete protected byte string has the following layout.

    P = salt[16] || uint8(L) || magic[L] || payload || 0x7c || ASCII(NN)

Here C<||> denotes concatenation and C<0x7c> is a literal pipe byte. L is the unsigned
current-width byte, from 16 through 64. The magic number is a fresh
fixed-width binary string of L bytes and may contain leading zeroes. It
contributes to the FNA walk before the application bytes. The geometric
C<magic> parameter retains its value of 4. The last three bytes, for
example C<|32>, ask the receiver to use 32 magic bytes in its next send.
Their position is counted from the end. Binary payloads may contain NULs,
pipes, and any apparent trailer. C<open_message> returns only the
application bytes.

A verified request applies to the next successfully sealed outgoing
record. If several arrive first, the latest replaces the previous one.
In the absence of a pending request, the sender chooses a width uniformly
from 16 to 64, excluding its own last sent width if present. A new
advertised width excludes the current send width and the last received
width when known. The encrypted current-width byte also allows the peers
to parse messages that crossed in transit. Equal payloads can yield
different vertex counts. The finite range allows counts to recur.

The sender checks the entire salted envelope by local decoding. An
ambiguous path retries at the same starting cursor with the same envelope,
fresh salt and a new base, up to eight attempts. Let B be the header
followed by the LF-terminated decimal coordinates, P the full protected
byte string including its salt, and A the record's authentication key.

    inner = HMAC-SHA256(A, "plain\0" || SHA256(B) || P)
    outer = HMAC-SHA256(A, "wire\0"  || B || inner)
    wire  = B || inner || outer

The receiver verifies the outer tag before walking the curve. Only a
fully authenticated, well-formed envelope updates the receiving cursor,
chain and pending length. Delivery must be ordered within each direction.

=head2 direction_count

    my $n = $session->direction_count;

Returns the negotiated number of FNA directions per record, from 4 through 32.

=head2 seal_message

    my $wire_record = $session->seal_message($octets);

Returns a binary record for the other peer. Accepts arbitrary bytes,
including an empty string. Prepends a fresh 16-byte random salt, computes
the FNA coordinates and verifies that the local decoder recovers the salt
and every input byte. If rounded coordinates are ambiguous, retries with
fresh salt. Throws an exception after eight unsuccessful attempts.
The default profile authenticates the record with its per-message key.
Serialize calls for each sending stream and send the resulting bytes
once, in order. If a transport write is partial, continue writing the
same record.

=head2 open_message

    my $octets = $session->open_message($wire_record);

Verifies the incoming record's HMAC before parsing its coordinates.
Checks the recovered plaintext against a second tag, removes the salt
and returns the original byte string. A peer's record must be opened
with the receiving session for that exchange. The default profile
requires in-order delivery. A duplicate, a future record or a failed
authentication leaves the receiving chain at the same step. Resume with
the expected record or establish a new session if it was lost. Use an
exception handler to distinguish failure from a valid empty message.

    my $plain;
    my $ok = eval { $plain = $session->open_message($record); 1 };
    die "Record rejected: $@" unless $ok;

=head1 SYMMETRIC FNA AND DIGEST METHODS

=head2 new

    my $fna = Crypt::FNA->new({
        angle  => [0, 60, -60, 0],
        r      => 7,
        square => 4096,
        magic  => 3,
        salted => 'true',
    });

C<new()> or C<new({})> uses the defaults below. An attribute accessor reads
the current value without an argument and sets it when given an argument.
Use identical geometry and salting settings for encryption and decryption.

=over 4

=item C<angle>

Ordered array reference of initial directions in decimal degrees.
The default is C<[0, 60, -60, 0]>.

=item C<r> and C<square>

Curve order and side length of the square drawing area. The default order
is 7 and the default side is 4,096. Both affect the segment length.

=item C<magic>

Offset in the number of segments traversed for each byte. Use a digit
from 1 through 9. The default is 3.

=item C<salted>

Use the lowercase strings C<'true'> and C<'false'>. The default
is C<'false'>. Setting C<'true'> adds C<magic ** 2> random decimal digits
before processing the payload. Session methods always apply their own salt.

=item C<background> and C<foreground>

Three-element RGB array references, with components from 0 through 255.
The defaults are white C<[255, 255, 255]> and black C<[0, 0, 0]>.

=item C<message>

Returns an array reference containing validation and file
diagnostics. Some successful operations leave an empty-string entry.
A numeric zero is a diagnostic code. Filter by length to retain it.

    my @codes = grep { defined($_) && length($_) } @{ $fna->message };

=back

=head2 encrypt_file

    $fna->encrypt_file($input_path, $coordinates_path);

Reads a non-empty input as bytes and writes two decimal coordinates per
byte, one coordinate per line. Salting adds coordinate pairs for its prefix.

=head2 decrypt_file

    $fna->decrypt_file($coordinates_path, $output_path);

Reconstructs bytes from an FNA coordinate file using the same
geometry and salting settings. Writes binary output. Use separate input
and output paths for both file methods.

=head2 encrypt_scalar

    my @coordinates = $fna->encrypt_scalar($octets);

Returns the coordinate list for a non-empty byte string. Capture the
return value in list context.

=head2 decrypt_scalar

    my $octets = $fna->decrypt_scalar(@coordinates);

Takes the flat coordinate list returned by C<encrypt_scalar> and returns
the recovered byte string.

=head2 mac

    my $fingerprint = $fna->mac($input_path);

Computes the FNA file digest with salting disabled. The method
uses L<Tie::File> and writes a temporary coordinate file at the input path
with the literal suffix C<fna> appended. It overwrites that path and
removes it on success. Choose an input path whose sibling is free.
The fingerprint concatenates the last Y and X coordinates and strips
decimal points and minus signs.

=head2 mac_scalar

    my $fingerprint = $fna->mac_scalar($octets);

Computes the FNA scalar digest with salting disabled. It
concatenates the last X and Y coordinates and removes decimal points.
C<mac> and C<mac_scalar> use different serializations. Both are geometric
fingerprints. Session integrity uses HMAC-SHA256.

=head2 make_fract

    $fna->make_fract('koch', 1);     # writes koch.png

Draws the curve in PNG format using L<GD::Simple>. Supply the filename
without its extension and a positive zoom factor. Use 1 for the original
scale. The image dimensions are C<square> by C<square> pixels.

=head1 GEOMETRY AND NUMERICAL CONVENTIONS

Let C<rho> be the number of initial directions. Refining each segment
into C<rho> segments gives C<rho ** r> segments at integer order C<r>.
For segment index C<k>, the implementation computes the parent index
and the position within that parent as follows.

    g(k, rho) = int(k / rho)
    p(k, rho) = k - rho * g(k, rho)

Each refinement adds the parent's heading and the heading at that
position in the base. With the initial directions C<[0, 60, -60, 0]>,
the four children of the 60-degree segment have headings C<[60, 120,
0, 60]>. Curve drawing and byte encoding use this same indexing rule.

C<set_starting_angle> saves the initial directions and converts the working
angles to radians. C<init_geometry> computes the starting coordinates and
segment length. C<evaluate_this_angle> combines the two headings.
C<evaluate_this_coords> advances the point using cosine and sine.
C<crypt_fract> walks a specified number of segments. C<calc_limit>
controls the angle cache. C<make_salt> supplies the prefix
when salting is enabled.

C<PI> is 3.14159. C<doublePI> is twice this value. The
C<float> constant is 5, the number of decimal places retained by
C<round>. Despite its name, C<round> truncates toward zero. C<mod>
takes the signed remainder in radians relative to C<doublePI> and
truncates it to that precision. For example,
C<Crypt::FNA::mod(-0.75)> returns C<-0.75>.

For an input byte of value C<b>, the encoder walks C<b + magic + 1>
segments from the preceding position and records the endpoint. The
decoder follows the same path until the recorded coordinates match and
recovers the byte from the number of steps. Distinct vertices can share
rounded coordinates.

=head1 DIAGNOSTICS

The handshake and session methods throw exceptions for invalid arguments,
unusable keys, failed signatures or confirmations, invalid records and
OpenSSL errors. A pending object can be consumed only once.

The symmetric FNA methods report the following diagnostic codes through C<message>.

    0          Invalid curve order
    2          Invalid square side length
    5          Invalid angle
    7, 8       Cannot open encryption input or output
    9, 10      Cannot open decryption input or output
    11         Cannot write PNG output
    12, 13     Invalid background RGB component or range
    14, 15     Invalid foreground RGB component or range
    16         GD::Simple could not be loaded
    18         Invalid zoom
    20, 21     Invalid magic or salted setting
    22, 23     Tie::File unavailable or fingerprint input cannot be read

Earlier documentation also listed codes 1, 3, 6 and 19 for order, side
length, angle notation and construction errors respectively. The current
validator does not emit those codes.

=head1 REQUIREMENTS AND EXAMPLES

For this release use the C<openssl> CLI, version 3.5.10 or a later compatible release, with
ML-KEM-768 and ML-DSA-65 enabled on a POSIX system providing F</dev/stdin>
and F</dev/stdout>. Standalone salted encryption uses C<openssl rand>.
The TCP examples also require L<IO::Socket::IP>.

F<examples/alice.pl> listens and F<examples/bob.pl> connects. Their guide
in F<examples/README.md> shows how to generate identities and run both
terminals. F<Guida_FNA_0.80_TOFU.md> gives the installation instructions
in Italian, the TCP message order and the trust-store format.
F<esempio_scambio.pl> demonstrates the default profile with verified PEMs in one process.
F<Procedura_scambio_FNA_0.72.md> describes the original v2 byte layout.

=head1 SECURITY CONSIDERATIONS

ML-KEM-768 and ML-DSA-65 are standardized primitives. The FNA handshake
and geometric cipher are experimental. The confidentiality of FNA's
coordinate stream has no established security proof. A path record for n
application bytes contains n+20+L coordinate pairs. The observed count
therefore bounds the application length within a window of 49 possibilities
or fewer. Earlier profiles use n+16 pairs. The FNA digests
are geometric fingerprints with no established collision-resistance bound.

The ratchet consumes each message key once per direction. A path session
retains the current chain keys, direction count, cursors and magic-width
state between records. Perl does not guarantee secure erasure of discarded scalars.
Disclosure of the current chain key permits derivation of future keys
in that direction. A fresh authenticated exchange is required to recover
after a compromise of session state, once the endpoints are trustworthy.
The fixed profile relies on application sequence checks to reject replays,
as implemented in the bundled chat.

An active intermediary at first contact can substitute an identity
if the operator trusts it without an independent fingerprint check.
Protect private PEMs and the local trust directory. Use the same peer ID
on reconnection. Verify intended key changes out of band.

=head1 SEE ALSO

L<NIST FIPS 203 (ML-KEM)|https://csrc.nist.gov/pubs/fips/203/final>,
L<NIST FIPS 204 (ML-DSA)|https://csrc.nist.gov/pubs/fips/204/final> and
L<RFC 5869 (HKDF)|https://www.rfc-editor.org/rfc/rfc5869>.

Mario Rossano's original Italian article describes the construction of
the FNA curve. L<http://www.perl.it/documenti/articoli/2010/04/anakryptfna.html>.

=head1 AUTHOR AND SUPPORT

Mario Rossano (Anak), C<software@netlogica.it>. Send bug reports to this
address with the module, Perl and OpenSSL versions and a minimal example.

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2009 Mario Rossano. Distributed under the Creative Commons
Attribution-NonCommercial-ShareAlike 2.5 Italy license. For permissions
beyond its scope, contact C<software@netlogicalab.com>.
L<https://creativecommons.org/licenses/by-nc-sa/2.5/it/>.

=cut
