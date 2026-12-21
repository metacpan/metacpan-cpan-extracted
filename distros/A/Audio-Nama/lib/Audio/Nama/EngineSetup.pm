# ----------- Engine Setup and Teardown -----------

package Audio::Nama;
use v5.34;
use warnings;
use feature qw(signatures isa);
no warnings qw(experimental::signatures experimental::isa);

use Carp;

sub reconfigure_engine {

	logsub((caller(0))[3]);

	# skip if command line option is set
	
	return if $config->{opts}->{R};
	refresh_wav_cache();
	update_jack_client_list();
	project_snapshot();
	Audio::Nama::Engine::sync_action('configure');
}

sub request_setup { 
	my ($package, $filename, $line) = caller();
    logpkg(__FILE__,__LINE__,'debug',"reconfigure requested in file $filename:$line");
	$setup->{changed}++
} 

sub generate_setup {Audio::Nama::Engine::sync_action('setup') }

sub start_transport { 
	logsub((caller(0))[3]);
	Audio::Nama::Engine::sync_action('start');

}

sub stop_transport { 

	logsub((caller(0))[3]); 
	Audio::Nama::Engine::sync_action('stop');
}
	
1;
__END__