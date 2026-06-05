#!/usr/bin/env node
// Synthesizes Zap's original, royalty-free menu/game theme — a punchy electric
// chiptune loop — and writes a 16-bit PCM WAV to argv[1]. Convert to m4a with
// afconvert afterward. Entirely generated here, so it shares no audio with any
// other app.
import { writeFileSync } from "node:fs";

const SR = 44100;
const out = process.argv[2] || "/tmp/zaptheme.wav";

const BPM = 134;
const beat = 60 / BPM;
const sixteenth = beat / 4;
const BARS = 8;
const beatsPerBar = 4;
const totalBeats = BARS * beatsPerBar;
const duration = totalBeats * beat;
const N = Math.floor(duration * SR);
const buf = new Float32Array(N);

const midi = (n) => 440 * Math.pow(2, (n - 69) / 12);

// Am – F – C – G, two times through (8 bars).
const prog = [
  { bass: 45, arp: [57, 60, 64, 69] }, // Am
  { bass: 41, arp: [53, 57, 60, 65] }, // F
  { bass: 48, arp: [60, 64, 67, 72] }, // C
  { bass: 43, arp: [55, 59, 62, 67] }, // G
];

const add = (i, v) => { if (i >= 0 && i < N) buf[i] += v; };

// Square-ish lead with a quick AD envelope.
function note(startSec, durSec, freq, gain, detune = 0) {
  const start = Math.floor(startSec * SR);
  const len = Math.floor(durSec * SR);
  for (let i = 0; i < len; i++) {
    const t = i / SR;
    const env = Math.min(1, t / 0.004) * Math.exp(-t * 7); // fast attack, plucky decay
    const s = Math.sign(Math.sin(2 * Math.PI * freq * t))
            + 0.5 * Math.sign(Math.sin(2 * Math.PI * (freq + detune) * t));
    add(start + i, s * env * gain);
  }
}

// Triangle bass.
function bass(startSec, durSec, freq, gain) {
  const start = Math.floor(startSec * SR);
  const len = Math.floor(durSec * SR);
  for (let i = 0; i < len; i++) {
    const t = i / SR;
    const env = Math.min(1, t / 0.006) * Math.min(1, (durSec - t) / 0.03);
    const ph = (freq * t) % 1;
    const tri = 2 * Math.abs(2 * ph - 1) - 1;
    add(start + i, tri * env * gain * 0.9);
  }
}

// Sine kick with pitch drop.
function kick(startSec, gain) {
  const start = Math.floor(startSec * SR);
  const len = Math.floor(0.13 * SR);
  for (let i = 0; i < len; i++) {
    const t = i / SR;
    const f = 130 * Math.exp(-t * 28) + 45;
    const env = Math.exp(-t * 16);
    add(start + i, Math.sin(2 * Math.PI * f * t) * env * gain);
  }
}

// Noise hat.
function hat(startSec, gain) {
  const start = Math.floor(startSec * SR);
  const len = Math.floor(0.04 * SR);
  for (let i = 0; i < len; i++) {
    const t = i / SR;
    add(start + i, (Math.random() * 2 - 1) * Math.exp(-t * 60) * gain);
  }
}

for (let bar = 0; bar < BARS; bar++) {
  const chord = prog[bar % prog.length];
  const barStart = bar * beatsPerBar * beat;
  // Kick on beats 1 & 3, hats on offbeats.
  for (let b = 0; b < beatsPerBar; b++) {
    const bt = barStart + b * beat;
    if (b % 2 === 0) kick(bt, 0.9);
    hat(bt + beat / 2, 0.18);
  }
  // Walking-ish bass: root on each beat, fifth on the 'and' of beat 4.
  for (let b = 0; b < beatsPerBar; b++) bass(barStart + b * beat, beat * 0.9, midi(chord.bass), 0.5);
  // 16th-note arpeggio, up-down through the chord tones.
  const pattern = [0, 1, 2, 3, 2, 1, 2, 3, 0, 1, 2, 3, 3, 2, 1, 0];
  for (let s = 0; s < 16; s++) {
    const tone = chord.arp[pattern[s] % chord.arp.length];
    // Lift the second half of the loop an octave for energy.
    const oct = bar >= 4 ? 12 : 0;
    note(barStart + s * sixteenth, sixteenth * 1.1, midi(tone + oct), 0.16, 1.5);
  }
}

// Soft clip + normalize.
let peak = 0;
for (let i = 0; i < N; i++) peak = Math.max(peak, Math.abs(buf[i]));
const norm = peak > 0 ? 0.85 / peak : 1;
const pcm = Buffer.alloc(N * 2);
for (let i = 0; i < N; i++) {
  let v = buf[i] * norm;
  v = Math.tanh(v * 1.2); // gentle saturation
  pcm.writeInt16LE(Math.max(-32767, Math.min(32767, Math.round(v * 32767))), i * 2);
}

// WAV header (mono, 16-bit).
const header = Buffer.alloc(44);
header.write("RIFF", 0);
header.writeUInt32LE(36 + pcm.length, 4);
header.write("WAVE", 8);
header.write("fmt ", 12);
header.writeUInt32LE(16, 16);
header.writeUInt16LE(1, 20);  // PCM
header.writeUInt16LE(1, 22);  // mono
header.writeUInt32LE(SR, 24);
header.writeUInt32LE(SR * 2, 28);
header.writeUInt16LE(2, 32);
header.writeUInt16LE(16, 34);
header.write("data", 36);
header.writeUInt32LE(pcm.length, 40);
writeFileSync(out, Buffer.concat([header, pcm]));
console.log(`wrote ${out} — ${duration.toFixed(1)}s, ${BPM} BPM Zap theme`);
