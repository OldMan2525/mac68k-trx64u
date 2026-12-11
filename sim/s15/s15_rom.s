| S15 micro "ROM" for the sound / RAM size bench (assembled by scripts/s15.sh, never a Mac ROM; nothing of Apple's in it).
| Plays a known waveform through the machine's SOUND BUFFER (as the Sound Manager does: 370 words, the sample = the high byte of each word, one word per scan line)
| and probes the RAM mirror structure. Defines from the command line (--defsym): BUF = CPU address of the sound buffer, VOL = VIA port A volume bits (0..7),
| DIS = 1: never enable the sound (PB7 stays 1), LO / HI = the two sample bytes (default 0x10 / 0xF0 = -112 / +112 after the -128 offset).
	.org 0
	.long 0x00000800			| SSP
	.long 0x00400100			| PC: the SE ROM space (the first access there switches the overlay off)
	.org 0x100
start:
	move.w #0x1111,0x000020		| the four probes: 4 MB = four different words, 1 MB = they all alias to the last one written
	move.w #0x2222,0x100020
	move.w #0x3333,0x200020
	move.w #0x4444,0x300020
	move.w 0x000020,0x000300
	move.w 0x100020,0x000302
	move.w 0x200020,0x000304
	move.w 0x300020,0x000306
	move.b #0x7F,0xEFE7FE		| VIA DDRA: bits 6:0 outputs
	move.b #VOL,0xEFFFFE		| regA: volume (bits 2:0), bit 6 = 0: main video buffer
	move.b #0x80,0xEFE5FE		| VIA DDRB: bit 7 (sound disable) is an output
	move.b #0x80,0xEFE1FE		| regB bit 7 = 1: sound off while the buffer is filled
	lea BUF,%a0
	move.w #184,%d0
1:	move.w #HIW,(%a0)+		| 185 words of +112
	dbra %d0,1b
	move.w #184,%d0
2:	move.w #LOW,(%a0)+		| 185 words of -112
	dbra %d0,2b
	.ifeq DIS
	move.b #0x00,0xEFE1FE		| regB bit 7 = 0: sound enabled
	.endif
	move.w #0x5A5A,0x000310		| "program reached its end" mark
3:	bra 3b
