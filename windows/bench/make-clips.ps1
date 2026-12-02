# Speaks three dictation-length clips to WAV with the built-in Windows voice, for bench.ps1.
# Synthetic speech is fine here: these measure latency, not accuracy.
Add-Type -AssemblyName System.Speech
$clips = @{
  'short'  = 'Can you push that to main?'
  'medium' = 'Hey, so I looked at the build this morning and the tests are failing on the Windows runner, can you take a look when you get a chance?'
  'long'   = 'Okay so here is the plan for the release. First we bump the version in the project file, then we build it locally and run the self check. After that we tag it, push the tag, and wait for the release workflow to attach the zip. Once that is green I will update the landing page so Windows visitors get the new download, and then we can tell everyone it is out.'
}
foreach ($name in $clips.Keys) {
  $s = New-Object System.Speech.Synthesis.SpeechSynthesizer
  $fmt = New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo(48000, [System.Speech.AudioFormat.AudioBitsPerSample]::Sixteen, [System.Speech.AudioFormat.AudioChannel]::Mono)
  $s.SetOutputToWaveFile((Join-Path $PSScriptRoot "$name.wav"), $fmt)
  $s.Speak($clips[$name]); $s.Dispose()
}
