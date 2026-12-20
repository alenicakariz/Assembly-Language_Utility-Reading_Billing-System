; =====================================================================
;  8086 UTILITY (WATER / ELECTRIC) METER READING & BILLING SYSTEM
;  Platform : emu8086 (Intel 8086, 16-bit, DOS INT 21h)
;
;  WHAT THE PROGRAM DOES
;    A console menu program that keeps up to 10 consumer meter accounts
;    in memory. Staff can register an account, record a meter reading to
;    generate a bill (tiered rate, system charge, lifeline discount),
;    take a cashier payment, look up one account, and view a summary.
;
;  FILE STATUS:
;    DONE   : [1] Register Consumer Meter Account
;             [2] Record Current Meter Reading & Generate Bill
;             [3] Record Bill Payment (Cashier)
;             [4] Search Consumer Statement
;             [5] Master Billing Summary
;
; =====================================================================

.model small                ; small model = one code segment + one data segment
.stack 100h                 ; 100h = 256 bytes of stack (CALL/RET, PUSH/POP)

; ---------------------------------------------------------------------
;  MACROS: text templates. The assembler pastes the lines in wherever
;  the macro name is written, so there is no CALL/RET for the macro itself.
;  show     : print a '$'-terminated string by label
;              show msg_x  ->  lea dx, msg_x  +  call print_str
;  fail_with: print an error string, then RET from the calling routine
;              (so one line both reports the error and leaves the routine)
;  Note: both overwrite DX, so never keep a value in DX across them.
; ---------------------------------------------------------------------
show macro text
    lea dx, text            ; DX = address of the string
    call print_str          ; INT 21h / AH=09h wrapper
endm

fail_with macro text
    lea dx, text            ; DX = address of the error string
    call print_str          ; print it
    ret                     ; leave the current subroutine at once
endm

; =====================================================================
.data
; =====================================================================
max_accounts equ 10         ; EQU = a named constant (uses no memory)
                            ; = number of consumer slots = length of each array

; ---------- SHARED parallel arrays (index 0..9) ----------
; "Parallel" = the same index in every array belongs to the same consumer.
; Consumer number 3 (index 2) is meter_ids[4], conn_type[2], prev_reading[4],
; and its name starts at cons_names + 40.   dw = 2 bytes, db = 1 byte.
meter_ids       dw 10 dup(0)        ; 10 words, all 0. 0 = empty slot. offset = idx*2
cons_names      db 200 dup('$')     ; 10 records x 20 bytes. offset = idx*20
                                    ; filled with '$' so every name ends with the
                                    ; string terminator that INT 21h/09h looks for
conn_type       db 10 dup(0)        ; 1 = Residential, 2 = Commercial. offset = idx
prev_reading    dw 10 dup(0)        ; last recorded meter reading (0-9999). offset = idx*2
last_usage      dw 10 dup(0)        ; consumption of last billing cycle. offset = idx*2
cons_bill       dw 10 dup(0)        ; current bill amount (0-65535). offset = idx*2
bill_status     db 10 dup(0)        ; 0 = unpaid / no bill, 1 = paid. offset = idx
total_collected dw 0                ; one word: sum of all payments (member 2 uses) 

; ---------- MASTER SUMMARY VARIABLES ----------
total_unpaid    dw 0        ; Total amount of unpaid bills
summary_count   db 0        ; Number of registered customers

; ---------- MASTER SUMMARY MESSAGES ----------
msg_sum_title   db 13,10,'====================== MASTER BILLING SUMMARY ======================',13,10,'$'

msg_sum_header  db 'ID   | CONSUMER NAME         | TYPE        | USAGE | BILL  | STATUS ',13,10,'$'

msg_sum_line    db '-----+-----------------------+-------------+-------+-------+--------',13,10,'$'

msg_sum_sep     db ' | $'

msg_no_customer db 'No recorded customers yet.',13,10,'$'

msg_sum_unpaid  db 13,10,'Total Unpaid Receivables: $'

msg_sum_cash    db 13,10,'Total Cash Collected: $'
                                                                
; ---------- DOS buffered input buffer (INT 21h / AH=0Ah) ----------
; Layout:  byte 0 = max chars DOS accepts INCLUDING Enter
;          byte 1 = filled in by DOS: how many characters were really typed
;          byte 2.. = the typed characters, then Enter (13)
; Example after typing "Ana":  20, 3, 'A', 'n', 'a', 13, ...
name_buf        db 20, 0, 21 dup(0)

; ---------- PART 1 temporaries (so registers are free while printing) ----
tmp_id          dw 0                ; the Meter ID being registered
tmp_type        db 0                ; connection type typed (1 or 2)
tmp_prev        dw 0                ; previous reading, kept for the statement
tmp_reading     dw 0                ; current reading just typed
tmp_usage       dw 0                ; consumption = current - previous
tmp_rate        dw 0                ; rate per unit chosen (12, 15 or 20)
tmp_basic       dw 0                ; basic charge = usage * rate
tmp_sys         dw 0                ; system charge (150 or 0)
tmp_disc        dw 0                ; lifeline discount (basic / 4 or 0)
tmp_bill        dw 0                ; total = basic + system - discount
; >>> other members: add your own tmp_ variables here <<<

; ---------- MESSAGES ----------
; How the strings work:  13,10 = CR + LF (go to the next line)
;                        '$'   = end of string (INT 21h / AH=09h stops there)
; Every message is printed with:  show <label>
; ---------- text: menu and banners ----------
msg_menu  db 13,10
          db '========================================',13,10
          db '   8086 UTILITY METER & BILLING SYSTEM',13,10
          db '========================================',13,10
          db ' [1] Register Consumer Meter Account',13,10
          db ' [2] Record Meter Reading & Bill',13,10
          db ' [3] Record Bill Payment (Cashier)',13,10
          db ' [4] Search Consumer Statement',13,10
          db ' [5] View Master Billing Summary',13,10
          db ' [6] Exit Program',13,10
          db '----------------------------------------',13,10
          db ' Enter Choice: $'
msg_line  db '========================================',13,10,'$'
msg_dash  db '----------------------------------------',13,10,'$'
msg_bye   db 13,10,'Program terminated. Goodbye!',13,10,'$'
msg_todo  db '[TODO] This option is not implemented yet.',13,10,'$' ; used by the stubs

; ---------- text: prompts (part 1) ----------
msg_ask_id    db 'Enter Meter ID (1001-9999): $'
msg_ask_name  db 'Enter Consumer Name: $'
msg_ask_type  db 'Select Connection [1-Residential, 2-Commercial]: $'
msg_ask_init  db 'Enter Initial Meter Reading (0-5000): $'
msg_ask_cur   db 'Enter Current Meter Reading (0-9999): $'

; ---------- text: errors (part 1) ----------
msg_invalid      db '[ERROR] Invalid number entered.',13,10,'$'
msg_bad_choice   db '[ERROR] Enter a choice from 1 to 6.',13,10,'$'
msg_id_range     db '[ERROR] Meter ID must be 1001-9999.',13,10,'$'
msg_duplicate    db '[ERROR] Meter ID already registered.',13,10,'$'
msg_full         db '[ERROR] Account storage is full (10 max).',13,10,'$'
msg_name_empty   db '[ERROR] Name cannot be empty.',13,10,'$'
msg_type_bad     db '[ERROR] Connection type must be 1 or 2.',13,10,'$'
msg_init_range   db '[ERROR] Initial reading must be 0-5000.',13,10,'$'
msg_not_found    db '[ERROR] Meter ID not found.',13,10,'$'
msg_cur_range    db '[ERROR] Reading must be 0-9999.',13,10,'$'
msg_rollback     db '[ERROR] Current reading is lower than previous reading.',13,10,'$'
msg_overflow     db '[ERROR] Bill exceeds 65535 (16-bit overflow). Reading rejected.',13,10,'$'
msg_unpaid_block db '[ERROR] Account has an unpaid bill. Record payment first.',13,10,'$'

; ---------- text: labels and fragments (part 1) ----------
msg_consumer    db 'Consumer: $'
msg_sep_type    db ' | Type: $'
msg_sep_prev    db ' | Prev Reading: $'
msg_residential db 'Residential$'
msg_commercial  db 'Commercial$'
msg_paid        db 'PAID$'
msg_unpaid      db 'UNPAID$'
msg_nobill      db 'NO BILL$'
msg_arrow       db ' -> $'
msg_open        db ' ($'
msg_units_end   db ' units)',13,10,'$'
msg_x           db ' x $'
msg_close       db ')$'
msg_life_note   db '  (25% Lifeline)$'
msg_lbr         db ' [$'
msg_rbr         db ']',13,10,'$'

msg_l_id       db 'Meter ID         : $'
msg_l_name     db 'Consumer Name    : $'
msg_l_type     db 'Connection Type  : $'
msg_l_read     db 'Meter Reading    : $'
msg_l_basic    db 'Basic Charge     : $'
msg_l_sys      db 'System Charge    : $'
msg_l_disc     db 'Lifeline Disc.   : $'
msg_l_total    db 'TOTAL AMOUNT DUE : $'
msg_bill_title db '        UTILITY BILLING STATEMENT',13,10,'$'

msg_ok_reg1    db '[OK] Consumer Meter Account $'
msg_ok_reg2    db ' registered.',13,10,'$'
msg_ok_bill    db '[OK] Bill generated. Previous reading updated to $'
msg_period     db '.',13,10,'$'
; ---------- text: part 3 (record bill payment) ----------
msg_ask_cash     db 'Enter Cash Tendered: $'
msg_sep_due      db ' | Amount Due: $'
msg_change       db 'CHANGE DUE: $'
msg_err_nobill   db '[ERROR] No bill yet. Record a meter reading first.',13,10,'$'
msg_err_paid     db '[ERROR] This bill is already PAID.',13,10,'$'
msg_err_short    db '[ERROR] Insufficient cash. Payment rejected.',13,10,'$'
msg_ok_pay1      db '[OK] Payment settled. Account $'
msg_ok_pay2      db ' marked as PAID.',13,10,'$'

; ---------- text: part 4 (search consumer statement) ----------
msg_soa_title    db '     CONSUMER STATEMENT OF ACCOUNT',13,10,'$'
msg_l_latest     db 'Latest Reading   : $'
msg_l_usage      db 'Last Usage       : $'
msg_l_curbill    db 'Current Bill     : $'
msg_l_status     db 'Payment Status   : $'
msg_units_nl     db ' units',13,10,'$'
; >>> other members: add your own prompts / messages here <<<

; =====================================================================
.code
; =====================================================================
;  MAIN PROGRAM : set up the segments, then repeat the menu until the
;  user chooses 6 (Exit).
;  Menu flow: show menu -> read choice -> compare with 1..6 -> call the
;  matching routine -> jump back to menu_loop.
; =====================================================================
main proc
    ; ---------- Set up the segment registers ----------
    mov ax, @data           ; @data = address of our .data segment
    mov ds, ax              ; DS = data segment (a constant can't be moved into DS
                            ; directly, so it goes through AX)
    mov es, ax              ; ES = DS (needed by REP MOVSB in store_name)

    ; ---------- Menu loop ----------
menu_loop:
    show msg_menu           ; draw the menu (its last line is the prompt)
    call read_number        ; AX = choice, CF=1 if not a valid number
    jnc mn_valid            ; CF=0 -> a number was typed, check which one
    show msg_bad_choice     ; letters / empty / too big -> error message
    jmp menu_loop           ; show the menu again

    ; ---------- Dispatch: compare AX with 1..6 ----------
    ; Each block reads: "if AX is not N, skip to the next test; if it is N,
    ; call that routine and go back to the menu."
mn_valid:
    cmp ax, 1
    jne mn_not1             ; not 1 -> try 2
    call register_account   ; option 1
    jmp menu_loop           ; routine finished -> back to the menu
mn_not1:
    cmp ax, 2
    jne mn_not2             ; not 2 -> try 3
    call record_reading     ; option 2
    jmp menu_loop
mn_not2:
    cmp ax, 3
    jne mn_not3             ; not 3 -> try 4
    call record_payment     ; option 3 (Part 3)
    jmp menu_loop
mn_not3:
    cmp ax, 4
    jne mn_not4             ; not 4 -> try 5
    call search_statement   ; option 4 (Part 4)
    jmp menu_loop
mn_not4:
    cmp ax, 5
    jne mn_not5             ; not 5 -> try 6
    call master_summary     ; option 5 (stub until member 3 adds it)
    jmp menu_loop
mn_not5:
    cmp ax, 6
    je mn_exit              ; 6 -> leave the program
    show msg_bad_choice     ; anything else (0, 7, 100...) is rejected
    jmp menu_loop

    ; ---------- Exit to DOS ----------
mn_exit:
    show msg_bye
    mov ax, 4C00h           ; AH=4Ch (terminate program), AL=00h (exit code 0)
    int 21h                 ; DOS ends the program and takes control back
main endp

; ##################  PART 1 : MEMBER 1  ##################

; =====================================================================
;  1. REGISTER CONSUMER METER ACCOUNT                      (MEMBER 1)
;  Flow : read ID -> check range -> check duplicate -> find a free slot
;         -> read name -> read type -> read initial reading -> save.
;  Rule : NOTHING is written to the arrays until ALL input is valid,
;         so a rejected registration never leaves a half-filled slot.
;  Regs : AX = number just read | SI = free slot index | DI = SI * 2
;  fail_with = print the error, then RET (back to the menu loop).
; =====================================================================
register_account proc
    call print_crlf             ; blank line before the prompts

    ; ---------- Step 1: Meter ID (1001-9999) ----------
    show msg_ask_id             ; print "Enter Meter ID (1001-9999): "
    call read_number            ; AX = number typed, CF=1 if not a valid number
    jnc reg_id_read             ; CF=0 -> valid number, keep going
    fail_with msg_invalid       ; CF=1 -> print error and return to the menu
reg_id_read:
    cmp ax, 1001                ; compare ID with the lowest allowed value
    jae reg_id_lo               ; Above or Equal (unsigned): ID >= 1001 is OK
    fail_with msg_id_range      ; ID < 1001 -> error and return
reg_id_lo:
    cmp ax, 9999                ; compare ID with the highest allowed value
    jbe reg_id_ok               ; Below or Equal (unsigned): ID <= 9999 is OK
    fail_with msg_id_range      ; ID > 9999 -> error and return
reg_id_ok:
    mov tmp_id, ax              ; save the ID, AX gets reused below

    ; ---------- Step 2: reject a duplicate Meter ID ----------
    call find_account           ; searches meter_ids for the ID in AX
    jc reg_not_dup              ; CF=1 = NOT found = good, ID is new
    fail_with msg_duplicate     ; CF=0 = found -> duplicate, error and return
reg_not_dup:

    ; ---------- Step 3: find a free slot ----------
    ; An empty slot holds 0 in meter_ids, so searching for 0 finds one.
    xor ax, ax                  ; AX = 0 (shortest way to clear a register)
    call find_account           ; CF=0 -> SI = free index, DI = SI * 2
    jnc reg_slot_ok             ; found a free slot
    fail_with msg_full          ; all 10 slots used -> error and return
reg_slot_ok:

    ; ---------- Step 4: consumer name (max 19 characters) ----------
    show msg_ask_name
    lea dx, name_buf            ; DX = address of the input buffer
    mov ah, 0Ah                 ; DOS function 0Ah = buffered keyboard input
    int 21h                     ; DOS stops accepting keys after 19 chars
    call print_crlf             ; move to the next screen line
    cmp name_buf[1], 0          ; byte 1 of the buffer = chars actually typed
    jne reg_name_ok             ; at least 1 char typed -> OK
    fail_with msg_name_empty    ; nothing typed -> error and return
reg_name_ok:

    ; ---------- Step 5: connection type (1 or 2) ----------
    show msg_ask_type
    call read_number
    jnc reg_type_read
    fail_with msg_invalid
reg_type_read:
    cmp ax, 1
    jb reg_type_bad             ; below 1 (i.e. 0) -> bad
    cmp ax, 2
    jbe reg_type_ok             ; 1 or 2 -> good
reg_type_bad:                   ; reached when AX < 1 or AX > 2
    fail_with msg_type_bad
reg_type_ok:
    mov tmp_type, al            ; type is 1 or 2, so it fits in AL (a byte)

    ; ---------- Step 6: initial meter reading (0-5000) ----------
    show msg_ask_init
    call read_number
    jnc reg_init_read
    fail_with msg_invalid
reg_init_read:
    cmp ax, 5000                ; limit for the starting reading
    jbe reg_init_ok             ; 0..5000 is OK (unsigned compare, so no < 0)
    fail_with msg_init_range

    ; ---------- Step 7: everything is valid, SAVE the record ----------
    ; SI/DI still point at the free slot found in Step 3.
    ;   word arrays (dw) use [DI]   -> offset = index * 2
    ;   byte arrays (db) use [SI]   -> offset = index * 1
reg_init_ok:
    mov prev_reading[di], ax    ; baseline reading for the first bill
    mov ax, tmp_id
    mov meter_ids[di], ax       ; writing the ID marks the slot as USED
    mov al, tmp_type
    mov conn_type[si], al       ; 1 = Residential, 2 = Commercial
    xor ax, ax                  ; AX = 0
    mov last_usage[di], ax      ; no billing cycle yet
    mov cons_bill[di], ax       ; no bill yet
    mov bill_status[si], 0      ; 0 = unpaid / no bill
    call store_name             ; copy name_buf -> cons_names + SI * 20

    show msg_ok_reg1            ; "[OK] Consumer Meter Account "
    mov ax, tmp_id
    call print_number           ; print the ID as decimal digits
    show msg_ok_reg2            ; " registered."
    ret                         ; back to the menu loop
register_account endp

; =====================================================================
;  2. RECORD CURRENT METER READING & GENERATE BILL        (MEMBER 1)
;  Flow : find account -> read current reading -> validate ->
;         consumption -> rate -> basic charge -> system charge ->
;         lifeline discount -> total -> save -> print statement.
;  Rule : the account arrays are updated only at the very end, after
;         every check has passed.
;  Regs : SI = account index, DI = SI * 2 (set by ask_find_account)
;         AX = working value, BX = rate (also used for previous reading)
; =====================================================================
record_reading proc
    call print_crlf
    call ask_find_account       ; asks for the ID; CF=1 = failed (msg shown)
    jnc rr_found                ; CF=0 -> SI / DI now point at the account
    ret                         ; not found or bad input -> back to the menu
rr_found:

    ; ---------- Block a second bill while one is still unpaid ----------
    ; (extra rule: a new bill would overwrite the unpaid one)
    cmp bill_status[si], 0
    jne rr_can_bill             ; status 1 = already paid -> OK to bill
    cmp cons_bill[di], 0
    je rr_can_bill              ; status 0 and bill 0 = nothing owed -> OK
    fail_with msg_unpaid_block  ; status 0 and bill > 0 = unpaid -> reject
rr_can_bill:

    ; ---------- Show the consumer line ----------
    show msg_consumer           ; "Consumer: "
    call print_name             ; name stored at cons_names + SI * 20
    show msg_sep_type           ; " | Type: "
    call print_type_long        ; "Residential" or "Commercial"
    show msg_sep_prev           ; " | Prev Reading: "
    mov ax, prev_reading[di]    ; word array -> use DI
    call print_number
    call print_crlf

    ; ---------- Read and validate the current reading ----------
    show msg_ask_cur
    call read_number
    jnc rr_cur_read
    fail_with msg_invalid
rr_cur_read:
    cmp ax, 9999
    jbe rr_cur_ok               ; must be 0..9999
    fail_with msg_cur_range
rr_cur_ok:
    mov tmp_reading, ax         ; keep the current reading for later
    cmp ax, prev_reading[di]    ; compare current with previous
    jae rr_forward              ; current >= previous is valid
    fail_with msg_rollback      ; meters cannot roll backward -> reject
rr_forward:

    ; ---------- Consumption (delta) = current - previous ----------
    mov bx, prev_reading[di]
    mov tmp_prev, bx            ; keep for the statement ("1200 -> 1340")
    sub ax, bx                  ; AX = current - previous
    mov tmp_usage, ax           ; AX stays = consumption for the checks below

    ; ---------- Choose the rate per unit (result goes in BX) ----------
    ;   Residential, usage <= 100 -> 12  |  Residential, usage > 100 -> 15
    ;   Commercial, any usage     -> 20
    cmp conn_type[si], 2        ; byte array -> use SI
    je rr_commercial
    cmp ax, 100                 ; residential tier test (AX = consumption)
    ja rr_res_high              ; Above (unsigned): usage > 100
    mov bx, 12                  ; usage <= 100
    jmp rr_rate_set
rr_res_high:
    mov bx, 15
    jmp rr_rate_set
rr_commercial:
    mov bx, 20                  ; flat commercial rate
rr_rate_set:
    mov tmp_rate, bx            ; keep the rate for the statement

    ; ---------- Basic charge = consumption * rate ----------
    ; MUL BX computes DX:AX = AX * BX. AX holds the low 16 bits and DX the
    ; high 16 bits. If DX is not 0 the answer is above 65535, so it would
    ; not fit in one word: reject instead of storing a wrong number.
    mul bx
    cmp dx, 0
    je rr_no_ovf                ; DX = 0 -> result fits in AX
    fail_with msg_overflow
rr_no_ovf:
    mov tmp_basic, ax

    ; ---------- System / environmental charge ----------
    ; Fixed 150, but only when the consumer used something (usage > 0).
    mov tmp_sys, 0              ; assume 0 first
    cmp tmp_usage, 0
    je rr_sys_done              ; usage = 0 -> no system charge
    mov tmp_sys, 150
rr_sys_done:

    ; ---------- Lifeline discount (25% off basic charge) ----------
    ; Only if Residential AND usage <= 30.
    ; SHR AX, 2 shifts all bits right 2 places = divide by 4 = 25%.
    ; Example: 240 = 11110000b  ->  00111100b = 60.
    mov tmp_disc, 0             ; assume no discount
    cmp conn_type[si], 1
    jne rr_disc_done            ; commercial -> no discount
    cmp tmp_usage, 30
    ja rr_disc_done             ; usage > 30 -> no discount
    mov ax, tmp_basic
    shr ax, 2                   ; AX = basic / 4
    mov tmp_disc, ax
rr_disc_done:

    ; ---------- Total bill = basic + system - discount ----------
    mov ax, tmp_basic
    add ax, tmp_sys             ; ADD sets the Carry flag if the sum > 65535
    jnc rr_sum_ok               ; no carry -> still fits in 16 bits
    fail_with msg_overflow
rr_sum_ok:
    sub ax, tmp_disc            ; the discount is never larger than basic
    mov tmp_bill, ax

    ; ---------- Save the results (only now are the arrays changed) ----------
    mov cons_bill[di], ax       ; AX still holds the total bill
    mov ax, tmp_usage
    mov last_usage[di], ax
    mov bill_status[si], 0      ; 0 = UNPAID
    mov ax, tmp_reading
    mov prev_reading[di], ax    ; this reading is the baseline for next cycle

    call print_bill_statement
    ret
record_reading endp

; ---------------------------------------------------------------------
;  print_bill_statement : prints the bill that record_reading just built
;  in : SI, DI = account;  tmp_* variables hold the computed values
;  Pattern for every line:  show <label>  ->  load value  ->  print_number
; ---------------------------------------------------------------------
print_bill_statement proc
    call print_crlf
    show msg_dash               ; ---------- line
    show msg_bill_title         ; "UTILITY BILLING STATEMENT"
    show msg_dash

    show msg_l_id               ; "Meter ID         : "
    mov ax, meter_ids[di]
    call print_number
    call print_crlf

    show msg_l_name             ; "Consumer Name    : "
    call print_name
    call print_crlf

    show msg_l_type             ; "Connection Type  : "
    call print_type_long
    call print_crlf

    show msg_l_read             ; "Meter Reading    : 1200 -> 1340 (140 units)"
    mov ax, tmp_prev
    call print_number
    show msg_arrow              ; " -> "
    mov ax, tmp_reading
    call print_number
    show msg_open               ; " ("
    mov ax, tmp_usage
    call print_number
    show msg_units_end          ; " units)" + new line

    show msg_l_basic            ; "Basic Charge     : 2100 (140 x 15)"
    mov ax, tmp_basic
    call print_number
    show msg_open
    mov ax, tmp_usage
    call print_number
    show msg_x                  ; " x "
    mov ax, tmp_rate
    call print_number
    show msg_close              ; ")"
    call print_crlf

    show msg_l_sys              ; "System Charge    : "
    mov ax, tmp_sys
    call print_number
    call print_crlf

    show msg_l_disc             ; "Lifeline Disc.   : "
    mov ax, tmp_disc
    call print_number
    cmp tmp_disc, 0
    je pbs_no_note              ; no discount -> skip the "(25% Lifeline)" note
    show msg_life_note
pbs_no_note:
    call print_crlf

    show msg_dash
    show msg_l_total            ; "TOTAL AMOUNT DUE : "
    mov ax, tmp_bill
    call print_number
    show msg_lbr                ; " ["
    call print_status           ; "UNPAID" (or "NO BILL" if the total is 0)
    show msg_rbr                ; "]" + new line
    show msg_line               ; ========== line

    show msg_ok_bill            ; "[OK] Bill generated. Previous reading updated to "
    mov ax, tmp_reading
    call print_number
    show msg_period             ; "." + new line
    ret
print_bill_statement endp

; ##################  STUBS: REPLACE WITH YOUR ROUTINES  ##################
;  Delete the stub, paste your proc here. Keep the same proc name so the
;  menu in main still calls it. Use your own label prefix.

;##################  PART 3 : RECORD BILL PAYMENT  ##################

; =====================================================================
;  3. RECORD BILL PAYMENT (CASHIER SETTLEMENT)
;  Flow : find account -> check there is an unpaid bill -> show amount
;         due -> read cash -> check cash >= bill -> print change ->
;         mark PAID -> add the bill to total_collected.
;  Rule : rejected if no reading has been billed yet (cons_bill = 0)
;         or the bill is already paid (bill_status = 1).
;  Regs : SI = account index, DI = SI * 2 (set by ask_find_account)
;         AX = cash typed, then the change
;  fail_with = print the error, then RET (back to the menu loop).
; =====================================================================
record_payment proc
    call print_crlf
    call ask_find_account       ; asks for the ID; CF=1 = failed (msg shown)
    jnc rp_found                ; CF=0 -> SI / DI now point at the account
    ret                         ; not found or bad input -> back to the menu
rp_found:

    ; ---------- Check 1: a bill must exist (cons_bill > 0) ----------
    cmp cons_bill[di], 0        ; word array -> use DI
    jne rp_has_bill             ; not 0 -> a reading was billed
    fail_with msg_err_nobill    ; 0 -> nothing to pay yet
rp_has_bill:

    ; ---------- Check 2: the bill must still be unpaid (status 0) ----------
    cmp bill_status[si], 0      ; byte array -> use SI
    je rp_unpaid                ; 0 = unpaid -> OK to collect
    fail_with msg_err_paid      ; 1 = already paid -> reject
rp_unpaid:

    ; ---------- Show "Consumer: <name> | Amount Due: <bill>" ----------
    show msg_consumer
    call print_name
    show msg_sep_due
    mov ax, cons_bill[di]
    call print_number
    call print_crlf

    ; ---------- Read the cash tendered ----------
    show msg_ask_cash
    call read_number            ; AX = cash, CF=1 if not a valid number
    jnc rp_cash_read
    fail_with msg_invalid
rp_cash_read:

    ; ---------- Cash must cover the bill ----------
    cmp ax, cons_bill[di]       ; compare cash with the bill
    jae rp_enough               ; Above or Equal (unsigned): cash >= bill
    fail_with msg_err_short     ; cash < bill -> reject, nothing changes
rp_enough:

    ; ---------- Change due = cash - bill ----------
    sub ax, cons_bill[di]       ; AX = change
    show msg_change             ; "CHANGE DUE: " (show keeps AX)
    call print_number
    call print_crlf

    ; ---------- Save: mark PAID and add to the collection total ----------
    mov bill_status[si], 1      ; 1 = PAID
    mov ax, cons_bill[di]
    add total_collected, ax     ; total of all bills paid so far

    show msg_ok_pay1            ; "[OK] Payment settled. Account "
    mov ax, meter_ids[di]
    call print_number
    show msg_ok_pay2            ; " marked as PAID."
    ret                         ; back to the menu loop
record_payment endp

;##################  PART 4 : SEARCH CONSUMER STATEMENT  ##################

; =====================================================================
;  4. SEARCH CONSUMER STATEMENT OF ACCOUNT
;  Flow : find account -> print Name, Connection Type, Latest Reading,
;         Last Billed Consumption, Current Bill Amount, Payment Status.
;  Rule : read-only, nothing in the arrays is changed.
;  Regs : SI = account index, DI = SI * 2 (set by ask_find_account)
;  Pattern for every line:  show <label>  ->  load value  ->  print it
; =====================================================================
search_statement proc
    call print_crlf
    call ask_find_account       ; asks for the ID; CF=1 = failed (msg shown)
    jnc ss_found                ; CF=0 -> SI / DI now point at the account
    ret                         ; not found or bad input -> back to the menu
ss_found:
    call print_crlf
    show msg_line               ; ========== line
    show msg_soa_title          ; "CONSUMER STATEMENT OF ACCOUNT"
    show msg_line

    show msg_l_id               ; "Meter ID         : "
    mov ax, meter_ids[di]
    call print_number
    call print_crlf

    show msg_l_name             ; "Consumer Name    : "
    call print_name
    call print_crlf

    show msg_l_type             ; "Connection Type  : "
    call print_type_long        ; "Residential" or "Commercial"
    call print_crlf

    show msg_l_latest           ; "Latest Reading   : "
    mov ax, prev_reading[di]    ; after billing, this holds the newest reading
    call print_number
    call print_crlf

    show msg_l_usage            ; "Last Usage       : 20 units"
    mov ax, last_usage[di]
    call print_number
    show msg_units_nl           ; " units" + new line

    show msg_l_curbill          ; "Current Bill     : "
    mov ax, cons_bill[di]
    call print_number
    call print_crlf

    show msg_l_status           ; "Payment Status   : "
    call print_status           ; PAID / UNPAID / NO BILL
    call print_crlf

    show msg_line
    ret                         ; back to the menu loop
search_statement endp


; ---------------------------------------------------------------------
;  master_summary : displays all registered customers and billing totals
;
;  in : Uses the existing customer and billing arrays.
;  out: Displays the customer table, unpaid receivables, and cash collected.
;
;  FLOW:
;    Display title and table headings.
;    Scan all account slots and display registered customers.
;    Display a placeholder if no customers are registered.
;    Calculate total unpaid bills by scanning the accounts again.
;    Display total unpaid receivables and total cash collected.
;
;  RULES:
;    - meter_ids[DI] = 0 means the account slot is empty.
;    - bill_status[SI] = 0 means unpaid or no bill.
;    - bill_status[SI] = 1 means paid.
;    - Only registered accounts with unpaid bills are added
;      to total_unpaid.
;    - total_collected is displayed but not modified here.
;
;  REGISTERS:
;    SI = customer index for byte arrays.
;    DI = customer offset for word arrays (SI * 2).
;    CX = loop counter.
;    AX = temporary value for displaying and adding amounts.
;
; ---------------------------------------------------------------------

master_summary proc

    call print_crlf

    ; ---------- Display table title and headings ----------
    show msg_sum_title
    show msg_sum_header
    show msg_sum_line

    ; ---------- Display registered customers ----------
    mov summary_count, 0

    xor si, si                  ; SI = 0, first customer
    xor di, di                  ; DI = 0, first word-array position
    mov cx, max_accounts        ; CX = 10 account slots

ms_display_loop:

    ; Check if the current account slot is occupied
    cmp meter_ids[di], 0
    je ms_display_next          ; Empty slot -> skip

    inc summary_count           ; Count registered customers

    ; ---------- Meter ID ----------
    mov ax, meter_ids[di]
    call print_number
    show msg_sum_sep

    ; ---------- Consumer Name ----------
    call print_name_cell
    show msg_sum_sep

    ; ---------- Connection Type ----------
    call print_type_cell
    show msg_sum_sep

    ; ---------- Usage ----------
    mov ax, last_usage[di]
    call print_number

    ; One space after usage to maintain the column width
    mov dl, ' '
    mov ah, 02h
    int 21h

    show msg_sum_sep

    ; ---------- Bill Amount ----------
    mov ax, cons_bill[di]
    call print_number
    show msg_sum_sep

    ; ---------- Payment Status ----------
    call print_status_cell

    call print_crlf

ms_display_next:

    inc si                      ; Next byte-array index
    add di, 2                   ; Next word-array position
    loop ms_display_loop

    ; ---------- Display placeholder when no customers exist ----------
    cmp summary_count, 0
    jne ms_has_customers

    show msg_no_customer

ms_has_customers:

    show msg_sum_line

    ; ---------- Calculate total unpaid receivables ----------
    mov total_unpaid, 0

    xor si, si
    xor di, di
    mov cx, max_accounts

ms_unpaid_loop:

    ; Ignore empty account slots
    cmp meter_ids[di], 0
    je ms_unpaid_next

    ; Ignore accounts that have already paid
    cmp bill_status[si], 0
    jne ms_unpaid_next

    ; Ignore accounts without an existing bill
    cmp cons_bill[di], 0
    je ms_unpaid_next

    ; Add unpaid bill to total_unpaid
    mov ax, total_unpaid
    add ax, cons_bill[di]
    mov total_unpaid, ax

ms_unpaid_next:

    inc si
    add di, 2
    loop ms_unpaid_loop

    ; ---------- Display total unpaid receivables ----------
    call print_crlf

    show msg_sum_unpaid

    mov ax, total_unpaid
    call print_number

    call print_crlf

    ; ---------- Display total cash collected ----------
    show msg_sum_cash

    mov ax, total_collected
    call print_number

    call print_crlf

    show msg_sum_line

    ret

master_summary endp

; =====================================================================
;  SHARED HELPER SUBROUTINES (used by all parts)
; =====================================================================

; ---------------------------------------------------------------------
;  ask_find_account : prompt for a Meter ID and look it up
;  out: CF=0 -> SI/DI set to the account;  CF=1 -> failed (msg printed)
;  Used by options 2, 3 and 4 so each does not repeat the same steps.
; ---------------------------------------------------------------------
ask_find_account proc
    show msg_ask_id         ; "Enter Meter ID (1001-9999): "
    call read_number        ; AX = ID typed, CF=1 if not a valid number
    jnc afa_read            ; CF=0 -> valid number, go search for it
    show msg_invalid        ; not a number -> error
    stc                     ; Set Carry = tell the caller "failed"
    ret
afa_read:
    call find_account       ; search meter_ids for the ID in AX
    jnc afa_done            ; CF=0 -> found, SI/DI are set, return success
    show msg_not_found      ; CF=1 -> no such account
    stc                     ; printing changes flags, so set CF again
afa_done:
    ret                     ; CF=0 if found (from find_account), CF=1 if failed
ask_find_account endp                                                           

; ---------------------------------------------------------------------
;  print_name_cell : prints consumer name inside a fixed-width cell
;
;  in : SI = customer index
;  out: Prints exactly 20 character positions.
;
; ---------------------------------------------------------------------

print_name_cell proc

    push ax
    push bx
    push cx
    push dx

    ; Get the starting address of the consumer name
    call get_name_ptr           ; DX = address of consumer name
    mov bx, dx                  ; BX = name pointer

    mov cx, 20                  ; Maximum name cell width

pnc_loop:

    mov al, [bx]                ; Get current character

    cmp al, '$'
    je pnc_padding              ; Name ended -> fill remaining spaces

    ; Display actual name character
    mov dl, al
    mov ah, 02h
    int 21h

    inc bx
    loop pnc_loop

    jmp pnc_done

pnc_padding:

    ; Fill the remaining positions with spaces
    mov dl, ' '
    mov ah, 02h
    int 21h

    inc bx
    loop pnc_padding

pnc_done:

    pop dx
    pop cx
    pop bx
    pop ax

    ret

print_name_cell endp

; ---------------------------------------------------------------------
;  print_type_cell : prints connection type inside a fixed-width cell
;
;  in : SI = customer index
;  out: Prints an 11-character connection type cell.
;
; ---------------------------------------------------------------------

print_type_cell proc

    push ax
    push dx

    ; Display connection type
    call print_type_long

    ; Commercial has 10 characters.
    ; Add one space to match the 11-character column.
    cmp conn_type[si], 2
    jne ptc_done

    mov dl, ' '
    mov ah, 02h
    int 21h

ptc_done:

    pop dx
    pop ax

    ret

print_type_cell endp

; ---------------------------------------------------------------------
;  print_status_cell : prints payment status inside a fixed-width cell
;
;  in : SI = customer index, DI = customer word-array offset
;  out: Prints a seven-character status cell.
;
; ---------------------------------------------------------------------

print_status_cell proc

    push ax
    push cx
    push dx

    ; Display the existing payment status
    call print_status

    ; Add spaces depending on the printed status
    cmp bill_status[si], 1
    je psc_paid

    cmp cons_bill[di], 0
    je psc_no_bill

    ; UNPAID = 6 characters
    mov dl, ' '
    mov ah, 02h
    int 21h

    jmp psc_done

psc_paid:

    ; PAID = 4 characters
    mov cx, 3
    jmp psc_spaces

psc_no_bill:

    ; NO BILL = 7 characters
    ; No additional spaces required.
    jmp psc_done

psc_spaces:

    mov dl, ' '
    mov ah, 02h
    int 21h

    loop psc_spaces

psc_done:

    pop dx
    pop cx
    pop ax

    ret

print_status_cell endp

; ---------------------------------------------------------------------
;  find_account : linear search of meter_ids
;  in : AX = ID to find (0 finds the first empty slot)
;  out: CF=0 found, SI = index, DI = index*2;  CF=1 not found
;  It checks slot 0, 1, 2 ... 9 one by one (SI counts slots, DI counts
;  bytes because every slot in a word array is 2 bytes wide).
; ---------------------------------------------------------------------
find_account proc
    push cx                 ; save CX, it is used as the loop counter
    xor si, si              ; SI = 0 -> start at the first slot
    xor di, di              ; DI = 0 -> first word of meter_ids
    mov cx, max_accounts    ; CX = 10 slots to check
fa_loop:
    cmp meter_ids[di], ax   ; this slot's ID equal to the ID we want?
    je fa_found             ; yes -> stop searching
    inc si                  ; next slot number
    add di, 2               ; next word (2 bytes further)
    loop fa_loop            ; CX = CX - 1, repeat while CX is not 0
    stc                     ; loop ended: all 10 checked, not found (CF=1)
    jmp fa_exit
fa_found:
    clc                     ; Clear Carry: found, SI and DI point at it (CF=0)
fa_exit:
    pop cx                  ; restore CX
    ret                     ; (POP and RET do not change CF)
find_account endp

; ---------------------------------------------------------------------
;  read_number : read an unsigned decimal from the keyboard until Enter
;  out: AX = value, CF=0 ok;  CF=1 if empty, non-digit, or > 65535
;  method: value = value*10 + digit for every typed digit
;  Example: typing 7 0 0 1 -> 0, 7, 70, 700, 7001
;  Regs : BX = running value | CX = digits typed | SI = error flag
; ---------------------------------------------------------------------
read_number proc
    push bx                 ; save the registers we use so the caller's
    push cx                 ; values (especially SI and DI) are not lost
    push dx
    push si
    xor bx, bx              ; BX = running value = 0
    xor cx, cx              ; CX = how many digits were typed = 0
    xor si, si              ; SI = error flag (0 = ok)
rn_next:
    mov ah, 01h             ; DOS function 01h: read one key WITH echo
    int 21h                 ; the key comes back in AL
    cmp al, 13              ; 13 = Enter -> the number is finished
    je rn_enter
    cmp al, '0'
    jb rn_bad               ; below '0' in ASCII -> not a digit
    cmp al, '9'
    ja rn_bad               ; above '9' -> not a digit
    sub al, '0'             ; ASCII -> digit 0..9 ('7' = 37h, minus 30h = 7)
    xor ah, ah              ; AH = 0, so AX = the digit
    push ax                 ; keep the digit on the stack
    mov ax, bx              ; AX = value so far
    mov dx, 10
    mul dx                  ; DX:AX = value * 10
    pop dx                  ; DX = digit (POP keeps MUL's carry flag)
    jc rn_bad               ; CF=1 -> value*10 did not fit in 16 bits
    add ax, dx              ; value*10 + digit
    jc rn_bad               ; carry -> above 65535
    mov bx, ax              ; store the new running value
    inc cx                  ; one more digit typed
    jmp rn_next             ; wait for the next key
rn_bad:
    mov si, 1               ; remember the error, keep reading until Enter
    jmp rn_next
rn_enter:
    call print_crlf         ; move to the next screen line
    cmp cx, 0               ; nothing typed -> fail
    je rn_fail
    cmp si, 0               ; any bad character or overflow -> fail
    jne rn_fail
    mov ax, bx              ; success: result goes back in AX
    clc                     ; CF=0 = success
    jmp rn_exit
rn_fail:
    xor ax, ax              ; AX = 0
    stc                     ; CF=1 = failure
rn_exit:
    pop si                  ; restore in reverse order
    pop dx
    pop cx
    pop bx
    ret
read_number endp

; ---------------------------------------------------------------------
;  print_number : print AX as an unsigned decimal
;  method: divide by 10 repeatedly, push remainders, pop them in
;  reverse order (most significant digit first)
;  Example 2250: 2250/10 = 225 r0, 225/10 = 22 r5, 22/10 = 2 r2, 2/10 = 0 r2.
;  Pushed 0,5,2,2 -> popped 2,2,5,0 -> prints "2250".
; ---------------------------------------------------------------------
print_number proc
    push ax                 ; save every register this routine changes
    push bx
    push cx
    push dx
    mov bx, 10              ; divisor
    xor cx, cx              ; CX = digit count
pn_div:
    xor dx, dx              ; DX:AX / BX needs DX = 0
    div bx                  ; AX = quotient, DX = remainder (a digit)
    push dx                 ; remember the digit
    inc cx                  ; count it
    cmp ax, 0
    jne pn_div              ; quotient not 0 yet -> keep dividing
pn_out:
    pop dx                  ; take the digits back (last pushed = first digit)
    add dl, '0'             ; digit -> ASCII
    mov ah, 02h             ; DOS function 02h: print the character in DL
    int 21h
    loop pn_out             ; CX = CX - 1, repeat for every digit
    pop dx                  ; restore the registers
    pop cx
    pop bx
    pop ax
    ret
print_number endp

; ---------------------------------------------------------------------
;  print_str : print the '$'-terminated string at DS:DX (AX preserved)
;  The show macro loads DX and calls this.
; ---------------------------------------------------------------------
print_str proc
    push ax                 ; setting AH would destroy the caller's AX
    mov ah, 09h             ; DOS function 09h: print string until '$'
    int 21h
    pop ax
    ret
print_str endp

; ---------------------------------------------------------------------
;  print_crlf : move to the start of the next line
;  13 = CR (carriage return: cursor to column 0), 10 = LF (line feed: down)
; ---------------------------------------------------------------------
print_crlf proc
    push ax
    push dx
    mov ah, 02h             ; DOS function 02h: print the character in DL
    mov dl, 13              ; CR
    int 21h
    mov dl, 10              ; LF
    int 21h
    pop dx
    pop ax
    ret
print_crlf endp

; ---------------------------------------------------------------------
;  get_name_ptr : in SI = index;  out DX = cons_names + SI*20
;  Example: index 2 -> 2 * 20 = 40 -> the 3rd name record.
; ---------------------------------------------------------------------
get_name_ptr proc
    push ax                 ; AX is used for the multiplication, so save it
    mov ax, si              ; AX = account index
    mov dx, 20              ; every name record is 20 bytes
    mul dx                  ; AX = index * 20 (DX:AX = AX * DX)
    add ax, offset cons_names ; + start address of the names array
    mov dx, ax              ; return the address in DX
    pop ax                  ; restore AX
    ret
get_name_ptr endp

; ---------------------------------------------------------------------
;  store_name : copy the typed name (name_buf) into the record at SI
;  in : SI = account index (name_buf was filled by INT 21h / AH=0Ah)
;  name_buf layout:  byte 0 = max size | byte 1 = chars typed | byte 2+ = text
;  REP MOVSB copies CX bytes from DS:SI to ES:DI, so SI and DI are used here
;  as POINTERS. That is why the account index in SI/DI is pushed first
;  and restored at the end.
; ---------------------------------------------------------------------
store_name proc
    push ax                     ; save every register this routine changes
    push cx
    push dx
    push si
    push di
    call get_name_ptr           ; DX = cons_names + SI * 20 (this record)
    mov di, dx                  ; DI = destination pointer (ES:DI)
    mov si, offset name_buf
    add si, 2                   ; SI = first typed character (DS:SI)
    mov cl, name_buf[1]         ; CL = number of characters typed
    xor ch, ch                  ; CX = count (CH = 0, so CX = CL)
    cld                         ; Direction flag = 0: copy forward
    rep movsb                   ; repeat CX times: [ES:DI] = [DS:SI], SI++, DI++
    mov al, '$'
    stosb                       ; write '$' after the name: [ES:DI] = AL, DI++
    pop di                      ; restore in reverse order
    pop si
    pop dx
    pop cx
    pop ax
    ret
store_name endp

; ---------------------------------------------------------------------
;  print_name : print the account name at SI (trimmed)
;  The record ends with '$', so print_str stops after the last letter.
; ---------------------------------------------------------------------
print_name proc
    push dx                 ; DX is changed by get_name_ptr, so save it
    call get_name_ptr       ; DX = address of this account's name
    call print_str          ; print it
    pop dx
    ret
print_name endp

; ---------------------------------------------------------------------
;  print_type_long : print "Residential" or "Commercial" for account SI
; ---------------------------------------------------------------------
print_type_long proc
    cmp conn_type[si], 1    ; 1 = Residential
    jne ptl_comm            ; not 1 -> it must be 2 = Commercial
    show msg_residential
    ret
ptl_comm:
    show msg_commercial
    ret
print_type_long endp

; ---------------------------------------------------------------------
;  print_status : PAID / UNPAID / NO BILL for the account at SI, DI
;  Order of the tests: paid first, then "nothing billed", else unpaid.
; ---------------------------------------------------------------------
print_status proc
    cmp bill_status[si], 1  ; 1 = paid
    jne ps_not_paid
    show msg_paid
    ret
ps_not_paid:
    cmp cons_bill[di], 0    ; status 0: is there any amount owed?
    jne ps_unpaid
    show msg_nobill         ; nothing billed yet (or a zero bill)
    ret
ps_unpaid:
    show msg_unpaid         ; status 0 and bill > 0
    ret
print_status endp

end main
