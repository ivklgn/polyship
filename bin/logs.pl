# Repository-local run archive. Invoked by logs.sh and the two read commands.
use strict;
use warnings;
use Fcntl qw(:DEFAULT :flock O_NOFOLLOW);
use JSON::PP;
use Time::HiRes qw(time sleep);
use POSIX qw(strftime);
use Encode qw(decode_utf8 encode_utf8);
use File::Temp qw(tempfile);

umask 0077;
my $json = JSON::PP->new->utf8->canonical;
my $command = shift;
my $common = shift;
my $root = "$common/polyship/logs";
my $journal = "$root/polyship.log";
my $now = int(time * 1000);
my $day = qr/\d{4}-\d\d-\d\d/;
my $run = qr/\d{6}-([0-9a-f]{8})/;
my $detail = qr/(?:ship|merge|review|tests(?:-\d+)?|conflict-\d+)\.log/;

sub fail { print STDERR "polyship: @_\n"; exit 2 }
sub stamp { strftime('%Y-%m-%dT%H:%M:%S',gmtime($_[0]/1000)) . sprintf('.%03dZ', $_[0]%1000) }
sub private_dir {
    my ($dir,$create) = @_;
    mkdir $dir if $create && !-e $dir;
    return 0 unless -e $dir || -l $dir;
    my @s = lstat $dir;
    fail("unsafe log directory $dir") unless -d _ && $s[4] == $< && !($s[2] & 0077);
    return 1;
}
sub entries {
    opendir(my $dh, shift) or die "$!\n";
    return grep { !/^\./ } readdir $dh;
}
sub read_result {
    my ($dir) = @_;
    return unless -f "$dir/result.json" && !-l "$dir/result.json";
    sysopen(my $fh, "$dir/result.json", O_RDONLY|O_NOFOLLOW) or return;
    local $/;
    my $r = eval { $json->decode(<$fh>) };
    return unless ref($r) eq 'HASH' && ($r->{schema_version}//0)==1
        && ($r->{command}//'') =~ /\A(?:ship|merge)\z/
        && ($r->{run_id}//'') =~ /\A[a-f0-9]{8}\z/ && $dir =~ /-\Q$r->{run_id}\E\z/
        && ($r->{pid}//'') =~ /\A[1-9]\d*\z/ && ($r->{started_ms}//'') =~ /\A\d+\z/
        && ref($r->{tests}) eq 'ARRAY' && ref($r->{stages}) eq 'ARRAY' && ref($r->{queue}) eq 'HASH';
    return $r;
}
sub save_result {
    my ($dir,$r) = @_;
    my ($fh,$path) = tempfile('.result-XXXXXXXX',DIR=>$dir,UNLINK=>1);
    print $fh $json->encode($r),"\n" or die "$!\n";
    close $fh or die "$!\n";
    rename $path,"$dir/result.json" or die "$!\n";
}
sub runs {
    my @rows;
    for my $date (grep { /^$day\z/ } entries($root)) {
        next unless private_dir("$root/$date");
        for my $name (grep { /^$run\z/ } entries("$root/$date")) {
            my $dir = "$root/$date/$name";
            next unless private_dir($dir);
            my $r = read_result($dir) or next;
            if ($r->{result} eq 'running') {
                $r->{result} = 'interrupted' unless kill 0,$r->{pid};
                $r->{duration_ms} = $now - $r->{started_ms} if $r->{result} eq 'running';
            }
            push @rows,[$dir,$r];
        }
    }
    return sort { $b->[1]{started_ms} <=> $a->[1]{started_ms} || $b->[0] cmp $a->[0] } @rows;
}
sub lock_journal {
    sysopen(my $lock,"$root/.lock",O_CREAT|O_WRONLY|O_NOFOLLOW,0600) or die "$!\n";
    flock $lock, LOCK_EX or die "$!\n";
    return $lock;
}
# Only remove known files of recognized, inactive runs. Never recurse.
sub prune {
    my $lock = lock_journal();
    my $bytes = 0;
    my $cut = stamp($now - 90*86400000);
    my %active;
    for (runs()) {
        my ($dir,$r) = @$_;
        if ($r->{result} eq 'running') { $active{$r->{run_id}}=1; next }
        my $age = $now - ($r->{finished_ms}//$r->{started_ms});
        my @files = grep { /^$detail\z/ && !-l "$dir/$_" && -f "$dir/$_" } entries($dir);
        my $size = 0;
        $size += -s "$dir/$_" for @files;
        if ($age >= 7*86400000 || $bytes + $size > 500*1024*1024) {
            unlink "$dir/$_" or die "$!\n" for @files;
        } else {
            $bytes += $size;
        }
        next if $age < 90*86400000;
        unlink "$dir/result.json" or die "$!\n";
        rmdir $dir;
        rmdir substr($dir,0,rindex($dir,'/'));
    }
    return unless -f $journal;
    sysopen(my $in,$journal,O_RDONLY|O_NOFOLLOW) or die "$!\n";
    my $first = <$in>;
    return unless defined $first && $first lt $cut;
    seek($in,0,0) or die "$!\n";
    my ($out,$tmp) = tempfile('.journal-XXXXXXXX',DIR=>$root,UNLINK=>1);
    while (<$in>) {
        next if $_ lt $cut && / run=(\w+) / && !$active{$1};
        print $out $_ or die "$!\n";
    }
    close $out or die "$!\n";
    rename $tmp,$journal or die "$!\n";
}

sub field {
    my ($val) = @_;
    return $val if $val =~ m{\A[a-zA-Z0-9_./:+-]+\z};
    return $json->encode($val);
}
sub record {
    my ($dir,$r,$event,%fields) = @_;
    save_result($dir,$r);
    my $level = $fields{exit_code} || ($fields{result}//'') eq 'failed' ? 'ERROR' : 'INFO';
    my $line = join(' ',stamp($now),$level,"run=$r->{run_id}","event=$event",
        map { "$_=".field($fields{$_}) } sort keys %fields);
    my $lock = lock_journal();
    sysopen(my $out,$journal,O_CREAT|O_WRONLY|O_APPEND|O_NOFOLLOW,0600) or die "$!\n";
    print $out "$line\n" or die "$!\n";
    close $out or die "$!\n";
}
sub start {
    my ($cmd,$mode,$pid,$wt,$branch,$target,$version) = @_;
    prune();
    my $date = substr(stamp($now),0,10);
    private_dir("$root/$date",1) or die "$!\n";
    sysopen(my $rand,'/dev/urandom',O_RDONLY) or die "$!\n";
    read($rand,my $buf,4)==4 or die "$!\n";
    my $id = unpack('H*',$buf);
    my $dir = "$root/$date/".strftime('%H%M%S',gmtime($now/1000))."-$id";
    mkdir $dir or die "$!\n";
    my $r = {schema_version=>1, run_id=>$id, command=>$cmd, mode=>$mode, pid=>0+$pid,
        branch=>$branch, target=>$target, worktree=>$wt, polyship_version=>$version,
        result=>'running', started_ms=>$now, started_at=>stamp($now), stages=>[], tests=>[],
        queue=>{wait_ms=>0,target_changes=>0}, conflicts=>0};
    record($dir,$r,"$cmd.start",branch=>$branch,target=>$target,mode=>$mode);
    print "$dir\n";
}

# Worktrunk owns the rebase and the gate. Only split an identifiable hook
# block in a full transcript. A refusal or a conflict may precede any test.
# These markers affect diagnostics only, never a merge decision.
sub hook_output {
    my ($dir,$offset,$attempt) = @_;
    sysopen(my $in,"$dir/merge.log",O_RDONLY|O_NOFOLLOW) or return;
    seek($in,$offset,0) or return;
    my $out;
    while (<$in>) {
        if (/^◎ Running pre-merge / && !$out) {
            my $file = $attempt == 1 ? 'tests.log' : "tests-$attempt.log";
            sysopen($out,"$dir/$file",O_CREAT|O_EXCL|O_WRONLY|O_NOFOLLOW,0600) or die "$!\n";
        }
        next unless $out;
        return 'passed' if /^◎ Merging /;
        print $out $_ or die "$!\n";
        return 'failed' if /^✗ pre-merge command failed/;
    }
    return $out ? 'unknown' : undef;
}

sub update {
    my ($dir,$event,@args) = @_;
    my $suffix = substr($dir,length("$root/"));
    fail("invalid run directory") unless $dir eq "$root/$suffix" && $suffix =~ m{\A($day)/$run\z}
        && private_dir("$root/$1") && private_dir($dir);
    my $r = read_result($dir) or fail("missing result in $dir");
    my $tests = $r->{tests};
    my $q = $r->{queue};
    my %fields;
    if ($event eq 'stage') {
        my ($name,$rc,@meta) = @args;
        if (my $old = $r->{stages}[-1]) {
            my $ms = $old->{duration_ms} = $now - $old->{started_ms};
            $old->{exit_code} = 0+$rc;
            my %end = (duration_ms=>$ms,exit_code=>0+$rc);
            if ($old->{name} eq 'tests') {
                my $test = $tests->[-1];
                $test->{duration_ms}=$ms;
                $end{result}=$test->{result}=$rc ? 'failed' : 'passed';
                $end{attempt}=$test->{attempt};
            }
            record($dir,$r,"$old->{name}.finish",%end);
        }
        return unless $name;
        my $stage = {name=>$name,started_ms=>$now};
        push @{$r->{stages}}, $stage;
        if ($name eq 'review') {
            @fields{qw(agent model effort)}=@meta;
            $r->{review}={%fields};
        } elsif ($name eq 'tests') {
            @fields{qw(base head reason)}=@meta;
            $fields{attempt}=1;
            push @$tests,{%fields,started_ms=>$now,used_for_merge=>JSON::PP::false};
        } elsif ($name eq 'conflict') {
            $fields{round}=++$r->{conflicts};
        }
        $event="$name.start";
    } elsif ($event eq 'lock.wait') {
        $q->{waiting_since_ms}=$now;
    } elsif ($event eq 'lock.acquired') {
        my $start = delete $q->{waiting_since_ms};
        $fields{wait_ms} = $args[0] && defined $start ? $now-$start : 0;
        $q->{wait_ms} += $fields{wait_ms};
    } elsif ($event eq 'gate.request') {
        my ($base,$head,$try,$round,$custom) = @args;
        my $initial = @$tests && exists $tests->[0]{started_ms} ? $tests->[0] : {};
        my $moved = $initial->{base} && $initial->{base} ne $base;
        my $reason = $try>1 ? 'push_rejected' : $round>1 ? 'conflict_resolved' :
            $custom ? 'custom_test' : $moved ? 'target_changed' :
            !$initial->{head} ? 'initial' : $initial->{head} ne $head ? 'head_changed' : 'fast_path_refused';
        if ($moved && ($q->{last_base}//'') ne $base) {
            ++$q->{target_changes};
            record($dir,$r,'target.changed',from=>$q->{last_base}//$initial->{base},to=>$base);
        }
        $q->{last_base}=$base;
        my $number = 1 + @{$r->{gate_requests}||[]} + (exists $initial->{started_ms} ? 1 : 0);
        %fields=(reason=>$reason,base=>$base,head=>$head,attempt=>$number);
        $r->{gate_offset}=(-s "$dir/merge.log")//0 if $r->{mode} eq 'full';
        push @{$r->{gate_requests}},{%fields,requested_ms=>$now};
    } elsif ($event eq 'gate.return') {
        my $gate=$r->{gate_requests}[-1] or return;
        $gate->{returned_ms}=$now;
        $gate->{merge_exit_code}=0+$args[0];
        $fields{merge_exit_code}=0+$args[0];
        if (defined(my $offset=delete $r->{gate_offset})) {
            my $result=hook_output($dir,$offset,$gate->{attempt});
            if ($result) {
                $fields{hook_result}=$result;
                push @$tests,{%$gate,result=>$result,duration_ms=>undef,
                    used_for_merge=>($result eq 'passed' && !$args[0] ? JSON::PP::true : JSON::PP::false)};
            }
        }
    } elsif ($event eq 'gate.reused') {
        $tests->[0]{used_for_merge}=JSON::PP::true if @$tests;
    } elsif ($event eq 'push.rejected') {
        $tests->[-1]{used_for_merge}=JSON::PP::false if @$tests;
    } elsif ($event eq 'finish') {
        my ($rc,$outcome)=@args;
        $r->{finished_ms}=$now;
        $r->{finished_at}=stamp($now);
        $fields{duration_ms}=$r->{duration_ms}=$now-$r->{started_ms};
        $fields{exit_code}=$r->{exit_code}=0+$rc;
        $fields{result}=$r->{result}=$rc ? 'failed' : $outcome;
        for my $s (@{$r->{stages}}) {
            $r->{review}{duration_ms}=$s->{duration_ms} if $s->{name} eq 'review';
        }
        $event="$r->{command}.finish";
    } else { fail("unknown run event") }
    record($dir,$r,$event,%fields);
    if ($event =~ /^(ship|merge)\.finish$/ && defined $r->{finished_ms}) {
        my $hint="polyship logs $r->{run_id}";
        my $extra = $r->{mode} eq 'summary' ? ' (summary, use -o logs=full to archive output)' : '';
        print STDERR "polyship: queue wait $q->{wait_ms} ms";
        for my $test (@{$r->{gate_requests}||[]}) {
            next unless exists $test->{requested_ms};
            print STDERR ", gate requested ($test->{reason}, time unknown)";
        }
        print STDERR "\npolyship: $hint$extra\n";
    }
}

sub history {
    my ($out) = @_;
    fail('usage: polyship history [--json]') if @_ > 1 || defined($out) && $out ne '--json';
    my @rows = -d $root ? runs() : ();
    if ($out) { print $json->encode([map { $_->[1] } @rows]),"\n"; return }
    print "RUN       START (UTC)          RESULT         TOTAL     WAIT   TESTS    BRANCH\n";
    for (@rows) {
        my $r=$_->[1];
        my $ms = 0;
        $ms += $_->{duration_ms}//0 for @{$r->{tests}};
        my $tests = (grep { defined $_->{duration_ms} } @{$r->{tests}}) ? $ms.'ms' : '-';
        $tests = $tests eq '-' ? '?' : $tests.'+?' if $r->{gate_requests};
        printf "%s  %-19s  %-12s %6s  %7s  %-8s %s\n", $r->{run_id},substr($r->{started_at},0,19),
            $r->{result},defined $r->{duration_ms} ? int($r->{duration_ms}/1000).'s' : '?',
            $r->{queue}{wait_ms}.'ms', $tests, encode_utf8($r->{branch});
    }
}

sub stream {
    my ($path,$follow,$dir,$id) = @_;
    fail("missing regular log file $path") unless -f $path && !-l $path;
    sysopen(my $fh,$path,O_RDONLY|O_NOFOLLOW) or fail("cannot open $path: $!");
    fail("not a regular log file") unless -f $fh;
    $|=1;
    while (1) {
        if ($id) {
            while (<$fh>) { print if / run=\Q$id\E / }
            seek $fh,0,1;
        } else {
            while (sysread($fh,my $buf,65536)) { print $buf }
        }
        last unless $follow;
        if ($dir) {
            my $r = read_result($dir);
            $follow = $r && $r->{result} eq 'running' && kill(0,$r->{pid});
        }
        sleep 0.2;
    }
}
sub logs {
    my $wt=decode_utf8(shift);
    my ($id,$stage,$path,$follow,$all,$prune);
    while (@_) {
        my $opt=shift;
        if ($opt eq '--path') { $path=1 }
        elsif ($opt eq '--follow') { $follow=1 }
        elsif ($opt eq '--all') { $all=1 }
        elsif ($opt eq '--prune') { $prune=1 }
        elsif ($opt eq '--stage' && @_ && $_[0] =~ /\A(?:tests|review|merge|conflict|ship)\z/) { $stage=shift }
        elsif (!$id && $opt =~ /\A[a-f0-9]{8}\z/) { $id=$opt }
        else { fail('usage: polyship logs [ID] [--stage tests|review|merge|conflict|ship] [--path|--follow] | --all | --prune') }
    }
    fail("incompatible log selectors") if ($prune && ($all || $stage || $id || $follow || $path))
        || ($all && ($id || $stage)) || ($path && $follow);
    if ($prune) { prune() if -d $root; return }
    if ($all) {
        if ($path) { print "$journal\n"; return }
        return stream($journal,$follow);
    }
    my @hits = -d $root ? grep { $id ? $_->[1]{run_id} eq $id : $_->[1]{worktree} eq $wt } runs() : ();
    fail('no matching archived run; try polyship history') unless @hits;
    fail("ambiguous run ID") if $id && @hits>1;
    my ($dir,$r)=@{$hits[0]};
    if ($path && !$stage) { print "$dir\n"; return }
    if (!$stage && ($r->{mode} eq 'summary' || !-f "$dir/$r->{command}.log")) {
        return stream($journal,1,$dir,$r->{run_id}) if $follow;
        print STDERR "polyship: no archived output (summary or expired), showing the run summary\n";
        my $exit = defined $r->{exit_code} ? " (exit $r->{exit_code})" : '';
        print "$r->{run_id}  $r->{started_at}  $r->{command}  $r->{result}$exit\n";
        print encode_utf8("$r->{branch} -> $r->{target}\n");
        for my $s (@{$r->{stages}}) {
            my $elapsed = defined $s->{duration_ms} ? "$s->{duration_ms} ms" : $r->{result};
            my $error = $s->{exit_code} ? " (exit $s->{exit_code})" : '';
            print "  $s->{name}  $elapsed$error\n";
        }
        print "  queue wait  $r->{queue}{wait_ms} ms (included in merge)\n";
        for my $gate (@{$r->{gate_requests}||[]}) {
            print "  gate requested  $gate->{reason} (time unknown)\n";
        }
        print "  total  $r->{duration_ms} ms\n" if defined $r->{duration_ms};
        return;
    }
    $stage //= $r->{command};
    my @files = sort { length($a)<=>length($b) || $a cmp $b }
        grep { /^\Q$stage\E(?:-\d+)?\.log\z/ && !-l "$dir/$_" } entries($dir);
    fail("no archived $stage output for $r->{run_id} (absent, expired or summary only)") unless @files;
    for my $f (@files) {
        if ($path) { print "$dir/$f\n"; next }
        stream("$dir/$f",$follow && $f eq $files[-1],$dir);
    }
}

# Readers report missing history without creating any directories.
my $create = $command eq 'start';
private_dir("$common/polyship",$create) && private_dir($root,$create);
if ($command eq 'start') { start(map {decode_utf8($_)} @ARGV) }
elsif ($command eq 'event') { my $dir=shift; update($dir,map {decode_utf8($_)} @ARGV) }
elsif ($command eq 'history') { history(@ARGV) }
elsif ($command eq 'logs') { logs(@ARGV) }
else { fail("unknown log operation") }
