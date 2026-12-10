; cdswap.asm - the CD Swap test's boot floppy for the 86Box core.
;
; A boot sector that needs nothing but a PC BIOS, like probe.asm, and the
; same shape (built by the same make-floppy.py). Every eight BIOS timer ticks
; it asks the CD-ROM drive (ATAPI, the second drive of the XT-IDE card at
; 300h) what a CD driver asks, by programmed I/O:
;
;   TEST UNIT READY; when a command fails, REQUEST SENSE, and the sense key
;   is counted (2 NOT READY: no disc, or a disc going in; 6 UNIT ATTENTION:
;   the disc may have changed);
;   when the drive is ready, READ(10) of the volume descriptor (sector 16),
;   of the root directory it names, and of the file MARKER.TXT in it, whose
;   first byte is the disc's marker (tests/cd/make-iso.py makes the discs).
;
; What it found is kept in memory, where the gate reads it:
;
;   0000:0600  byte   the marker of the last successful read (0: none yet)
;   0000:0601  byte   the last result: 0 read, else the sense key, EEh no
;                     MARKER.TXT on the disc, FFh the drive did not answer
;   0000:0602  word   NOT READY answers
;   0000:0604  word   UNIT ATTENTION answers
;   0000:0606  word   successful reads of MARKER.TXT
;   0000:0608  byte   how many markers 0000:0610 holds
;   0000:060C  4 byte "CDS1", so a test can find the block
;   0000:0610  every marker read, each time it differs from the one before
;              (up to 32)
;
; Line 0 of the screen: "CD SWAP TEST M=x NR=xxxx UA=xxxx N=xxxx SEEN=...",
; the counts in hex.
; 8088 code only. Written for these tests; free to distribute.
        cpu 8086
        bits 16

R       equ 0x600               ; the results
BUF     equ 0x1000              ; the sector buffer's segment (0001:0000)

; Sector 1 loads the program (sectors 3 to 9 of track 0) to 0000:9000 and
; runs it; sector 2 is unused (probe.asm's shape).
        section boot start=0 vstart=0x7c00
        cli
        xor ax, ax
        mov ds, ax
        mov es, ax
        mov ss, ax
        mov sp, 0x7c00
        sti
.load:  mov ax, 0x0207          ; read 7 sectors
        mov bx, 0x9000
        mov cx, 0x0003          ; track 0, from sector 3
        xor dh, dh              ; head 0; dl is the boot drive
        int 0x13
        jc .load
        jmp 0x0000:0x9000
        times 510 - ($ - $$) db 0
        dw 0xaa55
        times 512 db 0          ; sector 2

        section main start=1024 vstart=0x9000

start:
        cli
        xor ax, ax
        mov ds, ax
        mov es, ax
        mov ss, ax
        mov sp, 0x7c00
        sti
        cld
        mov ax, 0x0003          ; 80x25 text
        int 0x10
        mov di, R               ; the results, zeroed
        mov cx, 32
        xor ax, ax
        rep stosw
        mov word [R + 12], 'CD'
        mov word [R + 14], 'S1'

main:
        mov ax, [0x46c]         ; the BIOS tick count
        mov [last], ax
        call probe
        call show
.wait:  mov ax, [0x46c]         ; until 8 ticks have passed (about 0.44 s;
        sub ax, [last]          ; a round takes about 0.1 s, so the drive is
        cmp ax, 8               ; mostly idle, as with a CD driver that polls)
        jae main
        hlt
        jmp .wait

; ---- what a CD driver asks ------------------------------------------------------
probe:
        mov si, pk_tur
        call command
        jc .fail
        mov ax, 16              ; the volume descriptor
        xor dx, dx
        call set_lba
        mov si, pk_read
        call command
        jc .fail
        push es
        mov ax, BUF
        mov es, ax
        mov ax, [es:158]        ; the root directory's sector (156: its record,
        mov dx, [es:160]        ; +2: the sector, little-endian)
        pop es
        call set_lba
        mov si, pk_read
        call command
        jc .fail
        push es                 ; MARKER.TXT among its records
        mov ax, BUF
        mov es, ax
        xor di, di
.rec:   mov cl, [es:di]         ; the record's length; 0 ends the sector
        or cl, cl
        jz .nofile
        cmp word [es:di + 33], 'MA'
        jne .next
        cmp word [es:di + 35], 'RK'
        jne .next
        cmp word [es:di + 37], 'ER'
        jne .next
        mov ax, [es:di + 2]     ; the file's sector
        mov dx, [es:di + 4]
        pop es
        call set_lba
        mov si, pk_read
        call command
        jc .fail
        push es
        mov ax, BUF
        mov es, ax
        mov al, [es:0]
        pop es
        mov [R], al             ; the marker
        mov byte [R + 1], 0
        inc word [R + 6]
        mov bl, [R + 8]         ; a marker other than the last joins the list
        xor bh, bh
        or bx, bx
        jz .add
        cmp al, [R + 15 + bx]
        je .done
.add:   cmp bx, 32
        jae .done
        mov [R + 16 + bx], al
        inc byte [R + 8]
.done:  ret
.next:  xor ch, ch
        add di, cx
        cmp di, 2048
        jb .rec
.nofile:
        pop es
        mov byte [R + 1], 0xee
        ret
.fail:  mov [R + 1], al
        ret

; dx:ax, a sector number, into pk_read (big-endian)
set_lba:
        mov [pk_read + 2], dh
        mov [pk_read + 3], dl
        mov [pk_read + 4], ah
        mov [pk_read + 5], al
        ret

; The packet at si. Carry clear when it succeeded; set when it did not, with
; al the sense key (asked for with REQUEST SENSE, and counted) or FFh when
; the drive did not answer.
command:
        call atapi
        jc .none
        test al, 0x01
        jnz .error
        clc
        ret
.none:  mov al, 0xff
        stc
        ret
.error: mov si, pk_sense
        call atapi
        jc .none
        test al, 0x01
        jnz .none
        push es
        mov ax, BUF
        mov es, ax
        mov al, [es:2]
        pop es
        and al, 0x0f
        cmp al, 2
        jne .n2
        inc word [R + 2]
.n2:    cmp al, 6
        jne .n6
        inc word [R + 4]
.n6:    stc
        ret

; One ATAPI command: PACKET (A0h) to the slave at 300h, the 12 bytes at si,
; then whatever data the drive sends, into BUF:0 (at most 2048 bytes). al:
; the drive's status at the end; carry set when it never answered.
atapi:
        push bx
        push cx
        push dx
        push di
        push es
        mov ax, BUF
        mov es, ax
        xor di, di
        push si
        call ide_wait
        jc .fail
        mov dx, 0x306           ; the slave
        mov al, 0xb0
        out dx, al
        call ide_wait
        jc .fail
        mov dx, 0x301           ; no DMA
        xor al, al
        out dx, al
        mov dx, 0x304           ; at most 2048 bytes at a time
        out dx, al
        inc dx
        mov al, 0x08
        out dx, al
        mov dx, 0x307
        mov al, 0xa0
        out dx, al
        call atapi_wait
        jc .fail
        test al, 0x01
        jnz .done
        test al, 0x08
        jz .done
        pop si
        push si
        mov cx, 6               ; the packet, a word at a time: on the XT-IDE
.pk:    lodsw                   ; card the high byte first, at +8, then the
        mov dx, 0x308           ; low byte, which writes the word
        xchg al, ah
        out dx, al
        xchg al, ah
        mov dx, 0x300
        out dx, al
        loop .pk
.data:  call atapi_wait
        jc .fail
        test al, 0x01
        jnz .done
        test al, 0x08
        jz .done                ; no more data: the command is over
        mov dx, 0x304           ; how many bytes this time
        in al, dx
        mov cl, al
        inc dx
        in al, dx
        mov ch, al
        inc cx
        shr cx, 1
        cmp di, 2048            ; never past the buffer
        jae .done
.rd:    mov dx, 0x300           ; the low byte reads the word,
        in al, dx
        mov dx, 0x308           ; the high byte waits at +8
        mov ah, al
        in al, dx
        xchg al, ah
        stosw
        loop .rd
        jmp .data
.done:  pop si
        clc
        jmp .out
.fail:  pop si
        mov al, 0xff
        stc
.out:   pop es
        pop di
        pop dx
        pop cx
        pop bx
        ret

; until the drive is not busy, a long wait (a CD drive seeks); al: its
; status; carry set if it never answered
atapi_wait:
        mov bx, 32
.o:     mov dx, 0x307
        mov cx, 0xffff
.w:     in al, dx
        cmp al, 0xff
        je .gone
        test al, 0x80
        jz .ok
        loop .w
        dec bx
        jnz .o
.gone:  stc
        ret
.ok:    clc
        ret

; until the drive is not busy; carry set if it stays busy (or is not there)
ide_wait:
        mov dx, 0x307
        mov cx, 0xffff
.w:     in al, dx
        cmp al, 0xff
        je .gone
        test al, 0x80
        jz .done
        loop .w
.gone:  stc
        ret
.done:  clc
        ret

; ---- the screen -------------------------------------------------------------------
show:
        mov ah, 0x02            ; cursor to 0,0
        xor bh, bh
        xor dx, dx
        int 0x10
        mov si, t_title
        call puts
        mov al, [R]
        or al, al
        jnz .m
        mov al, '-'
.m:     call putc
        mov si, t_nr
        call puts
        mov ax, [R + 2]
        call puthex
        mov si, t_ua
        call puts
        mov ax, [R + 4]
        call puthex
        mov si, t_n
        call puts
        mov ax, [R + 6]
        call puthex
        mov si, t_seen
        call puts
        mov si, R + 16
        mov cl, [R + 8]
        xor ch, ch
        jcxz .end
.s:     lodsb
        push cx
        call putc
        pop cx
        loop .s
.end:   ret

puts:                           ; ds:si, zero-terminated
        lodsb
        or al, al
        jz .done
        call putc
        jmp puts
.done:  ret

putc:                           ; al
        mov ah, 0x0e
        xor bx, bx
        int 0x10
        ret

puthex:                         ; ax as four hex digits (8088 code: a
        mov dx, ax              ; rotate by more than one needs cl)
        mov di, 4
.digit: mov cl, 4
        rol dx, cl
        mov al, dl
        and al, 0x0f
        add al, '0'
        cmp al, '9'
        jbe .out
        add al, 'A' - '9' - 1
.out:   push dx
        call putc
        pop dx
        dec di
        jnz .digit
        ret

t_title: db 'CD SWAP TEST M=', 0
t_nr:   db ' NR=', 0
t_ua:   db ' UA=', 0
t_n:    db ' N=', 0
t_seen: db ' SEEN=', 0
last:   dw 0
pk_tur:   db 0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0     ; TEST UNIT READY
pk_sense: db 0x03, 0, 0, 0, 18, 0, 0, 0, 0, 0, 0, 0    ; REQUEST SENSE, 18 bytes
pk_read:  db 0x28, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0     ; READ(10), one sector

        times 3584 - ($ - $$) db 0
