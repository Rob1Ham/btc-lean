import BitcoinProofs.Wallet.Obligations
import Bitcoin.Wallet.RuleAttr
import Mathlib.Tactic

/-!
# Descriptor checksum laws

This file proves the checksum-row obligations for
`Bitcoin.Wallet.Descriptor.Checksum` and `...Parse.checkChecksum` that are
visible in `BitcoinProofs.Wallet.Obligations`:

* `DESC-001`: the empty-string sentinel is returned exactly when a payload
  character is outside `INPUT_CHARSET`;
* `DESC-003`: the final state is obtained by eight zero `polyMod` steps and
  one XOR with `1`;
* `DESC-004`: the eight output characters are the base-32 slices of that
  final state, looked up in `CHECKSUM_CHARSET`;
* `DESC-005`: `AddChecksum` is payload `#` checksum, definitionally;
* `DESC-006`: two or more `#` characters are rejected before any length or
  equality test;
* `DESC-007`: a required checksum with no `#` gives `missingChecksum`.

The descriptive helper lemmas (`charsetIndex_*`, `loop_none`) are not
tagged: they are proof plumbing for `DESC-001`, not independent census
rows.

## What is not modelled

* No error-detection distance or collision-resistance claim is made; the
  checksum remains a typo detector.
* `DESC-002` (the three-character class grouping) is not proved here.
* `DESC-008`/`DESC-009`: the append-shaped obligations are proved in the final
  section (`checkChecksum_checksumLength`, `checkChecksum_mismatch`, and their
  `parse` corollaries). They rest on `splitOn_hash_append`, which shows that
  `String.splitOn "#"` splits `payload ++ "#" ++ checksum` into exactly the two
  parts when neither contains `#`; Lean core has no lemma for the legacy,
  position-based `splitOn`, so the file proves it. The rows are not re-tagged
  here; the row ledger and obligation register are left unchanged.
* `DESC-005`: `addChecksum_length_of_valid` adds the guarded statement (a valid
  payload gets `#` plus an eight-character suffix) next to the unconditional
  `addChecksum_eq`.
* `Parse` still decides descriptor grammar; nothing here claims that a
  checksum-valid payload parses to a valid descriptor (`DESC-010`).
-/

namespace BitcoinProofs.Wallet.Desc

open Bitcoin.Wallet.Descriptor

/-! ## Character-set plumbing -/

/-- `charsetIndex.go` returns `none` exactly for characters absent from the
scanned suffix. -/
theorem charsetIndex_go_none (ch : Char) :
    ∀ (i : Nat) (cs : List Char), charsetIndex.go ch i cs = none ↔ ch ∉ cs := by
  intro i cs
  induction cs generalizing i with
  | nil => simp [charsetIndex.go]
  | cons x xs ih =>
      rw [charsetIndex.go]
      split
      · rename_i h
        simp [h]
      · rename_i h
        rw [ih (i + 1)]
        constructor
        · intro hn hmem
          rcases List.mem_cons.mp hmem with rfl | hmem
          · exact h rfl
          · exact hn hmem
        · intro hmem hx
          exact hmem (by simp [hx])

/-- `charsetIndex` misses exactly the characters outside `inputCharset`. -/
theorem charsetIndex_none (ch : Char) :
    charsetIndex inputCharset ch = none ↔ ch ∉ inputCharset.toList := by
  unfold charsetIndex
  exact charsetIndex_go_none ch 0 inputCharset.toList

/-- The payload loop fails exactly on a character outside `inputCharset`. -/
theorem loop_none (cs : List Char) :
    ∀ (c cls : UInt64) (count : Nat),
      descriptorChecksum.loop cs c cls count = none ↔
        ∃ ch ∈ cs, charsetIndex inputCharset ch = none := by
  induction cs with
  | nil => intro c cls count; simp [descriptorChecksum.loop.eq_1]
  | cons x xs ih =>
      intro c cls count
      rw [descriptorChecksum.loop.eq_2]
      split
      · rename_i hx
        constructor
        · intro _; exact ⟨x, by simp, hx⟩
        · intro _; rfl
      · rename_i pos hpos
        by_cases hc : count + 1 = 3
        · rw [if_pos hc]
          have h := ih (polyMod (polyMod c (pos % 32).toUInt64)
            (cls * 3 + (pos / 32).toUInt64)) 0 0
          rw [h]
          constructor
          · rintro ⟨y, hy, hyi⟩; exact ⟨y, by simp [hy], hyi⟩
          · rintro ⟨y, hy, hyi⟩
            rcases List.mem_cons.mp hy with rfl | hy'
            · rw [hpos] at hyi; contradiction
            · exact ⟨y, hy', hyi⟩
        · rw [if_neg hc]
          have h := ih (polyMod c (pos % 32).toUInt64)
            (cls * 3 + (pos / 32).toUInt64) (count + 1)
          rw [h]
          constructor
          · rintro ⟨y, hy, hyi⟩; exact ⟨y, by simp [hy], hyi⟩
          · rintro ⟨y, hy, hyi⟩
            rcases List.mem_cons.mp hy with rfl | hy'
            · rw [hpos] at hyi; contradiction
            · exact ⟨y, hy', hyi⟩

/-- `firstInvalidChar` is `some` exactly when the loop would fail. -/
theorem firstInvalidChar_isSome (s : String) :
    (firstInvalidChar s).isSome = true ↔
      ∃ ch ∈ s.toList, charsetIndex inputCharset ch = none := by
  rw [firstInvalidChar, List.find?_isSome]
  constructor
  · rintro ⟨ch, hch, h⟩
    exact ⟨ch, hch, by simpa using h⟩
  · rintro ⟨ch, hch, h⟩
    exact ⟨ch, hch, by simpa using h⟩

/-- **DESC-001.** Empty checksum iff an invalid payload character exists. -/
@[walletRule "DESC-001"]
theorem descriptorChecksum_eq_empty_iff (s : String) :
    descriptorChecksum s = "" ↔ (firstInvalidChar s).isSome := by
  unfold descriptorChecksum
  split
  · rename_i hnone
    constructor
    · intro _
      exact (firstInvalidChar_isSome s).2 ((loop_none s.toList 1 0 0).mp hnone)
    · intro _; rfl
  · rename_i c hc
    have hfi_false : (firstInvalidChar s).isSome ≠ true := by
      intro htrue
      have hex := (firstInvalidChar_isSome s).1 htrue
      have hnone := (loop_none s.toList 1 0 0).2 hex
      rw [hc] at hnone
      contradiction
    constructor
    · intro h
      have hlen := congrArg String.length h
      simp at hlen
    · intro h
      exact absurd h hfi_false

/-! ## Finalisation and emission -/

/-- **DESC-003.** Once the payload loop succeeds with state `c`, the final
value is `polyMod` iterated eight times with zero, XOR `1`, and each output
character is the corresponding five-bit slice of that value. -/
@[walletRule "DESC-003"]
theorem descriptorChecksum_final (s : String) (c : UInt64)
    (hc : descriptorChecksum.loop s.toList 1 0 0 = some c) :
    descriptorChecksum s =
      (let c := descriptorChecksum.shift 8 c ^^^ (1 : UInt64)
       String.ofList ((List.range 8).map fun j =>
         let idx := ((c >>> (5 * (7 - j)).toUInt64).toNat % 32)
         listGetD checksumCharset.toList idx 'q')) := by
  unfold descriptorChecksum
  rw [hc]

/-- **DESC-004.** The character list of a successful checksum is exactly the
eight base-32 slices looked up in `CHECKSUM_CHARSET`. -/
@[walletRule "DESC-004"]
theorem descriptorChecksum_toList (s : String) (c : UInt64)
    (hc : descriptorChecksum.loop s.toList 1 0 0 = some c) :
    (descriptorChecksum s).toList =
      (List.range 8).map (fun j =>
        let idx := (((descriptorChecksum.shift 8 c ^^^ (1 : UInt64)) >>>
          (5 * (7 - j)).toUInt64).toNat % 32)
        listGetD checksumCharset.toList idx 'q') := by
  rw [descriptorChecksum_final s c hc]
  simp

/-- **DESC-005.** Attachment is exactly payload, `#`, computed checksum. -/
@[walletRule "DESC-005"]
theorem addChecksum_eq (payload : String) :
    addChecksum payload = payload ++ "#" ++ descriptorChecksum payload := by
  rfl

/-! ## Separator and required-checksum gates -/

/-- **DESC-006.** More than two split parts (at least two `#`) is rejected
before any checksum inspection. -/
@[walletRule "DESC-006"]
theorem checkChecksum_multiple (input : String) (requireChecksum : Bool)
    (h : (input.splitOn "#").length > 2) :
    checkChecksum input requireChecksum =
      .error DescriptorError.multipleChecksums := by
  unfold checkChecksum
  rw [if_pos h]

/-- **DESC-007.** A required checksum with a single split part (no `#`) is
`missingChecksum`. -/
@[walletRule "DESC-007"]
theorem checkChecksum_missing (input : String)
    (h : (input.splitOn "#").length = 1) :
    checkChecksum input true = .error DescriptorError.missingChecksum := by
  unfold checkChecksum
  rw [if_neg (by omega : ¬ (input.splitOn "#").length > 2)]
  rcases hp : input.splitOn "#" with _ | ⟨p, rest⟩
  · simp_all
  · cases rest with
    | nil => simp [hp]
    | cons q rest => simp_all

/-! ## `String.splitOn "#"` on `payload ++ "#" ++ checksum`

`DESC-008`/`DESC-009` quantify over `payload ++ "#" ++ checksum`.  Lean core
ships no lemma about the legacy, position-based `String.splitOn`, so this
section proves the one fact the gate needs: when neither side contains `#`,
splitting `payload ++ "#" ++ checksum` at `"#"` gives `[payload, checksum]`.
The proof tracks byte positions with `sz`, the UTF-8 size of a character
list, and runs `String.splitOnAux` against `List.splitOnP`. -/

namespace SplitOnHash

open String

/-- UTF-8 byte size of a character list. -/
private def sz (l : List Char) : Nat := (l.map Char.utf8Size).sum

private theorem sz_nil : sz [] = 0 := rfl
private theorem sz_cons (c : Char) (l : List Char) : sz (c :: l) = c.utf8Size + sz l := by simp [sz]
private theorem sz_append (a b : List Char) : sz (a ++ b) = sz a + sz b := by simp [sz]

private theorem size_eq (l : List Char) : (String.ofList l).utf8ByteSize = sz l := by
  induction l with
  | nil => simp [sz]
  | cons c l ih =>
    rw [sz_cons, ← ih]
    have : String.ofList (c :: l) = String.singleton c ++ String.ofList l := by
      apply String.toList_injective; simp
    rw [this, String.utf8ByteSize_append, String.utf8ByteSize_singleton]


private theorem getAux (A : List Char) (c : Char) (B : List Char) (i : Nat) :
    Pos.Raw.utf8GetAux (A ++ c :: B) ⟨i⟩ ⟨i + sz A⟩ = c := by
  induction A generalizing i with
  | nil => simp [Pos.Raw.utf8GetAux, sz]
  | cons a A ih =>
    simp only [List.cons_append, Pos.Raw.utf8GetAux]
    rw [if_neg]
    · have := ih (i + a.utf8Size)
      have e : (⟨i⟩ : Pos.Raw) + a = ⟨i + a.utf8Size⟩ := rfl
      rw [e]
      have e2 : i + sz (a :: A) = i + a.utf8Size + sz A := by rw [sz_cons]; omega
      rw [e2]; exact this
    · intro h
      have h' := congrArg Pos.Raw.byteIdx h
      have := Char.utf8Size_pos a
      simp [sz_cons] at h'
      omega

private theorem get_at (P Q : List Char) (c : Char) (B : List Char) :
    Pos.Raw.get (String.ofList (P ++ Q ++ c :: B)) ⟨sz (P ++ Q)⟩ = c := by
  unfold Pos.Raw.get
  have := getAux (P ++ Q) c B 0
  simpa using this

private theorem go2_eq (A R : List Char) (i : Nat) :
    Pos.Raw.extract.go₂ (A ++ R) ⟨i⟩ ⟨i + sz A⟩ = A := by
  induction A generalizing i with
  | nil => cases R <;> simp [Pos.Raw.extract.go₂, sz]
  | cons a A ih =>
    simp only [List.cons_append, Pos.Raw.extract.go₂]
    rw [if_neg]
    · have e : (⟨i⟩ : Pos.Raw) + a = ⟨i + a.utf8Size⟩ := rfl
      have e2 : i + sz (a :: A) = i + a.utf8Size + sz A := by rw [sz_cons]; omega
      rw [e, e2, ih]
    · intro h
      have h' := congrArg Pos.Raw.byteIdx h
      have := Char.utf8Size_pos a
      simp [sz_cons] at h'
      omega

private theorem go1_eq (P R : List Char) (i e : Nat) :
    Pos.Raw.extract.go₁ (P ++ R) ⟨i⟩ ⟨i + sz P⟩ ⟨e⟩ = Pos.Raw.extract.go₂ R ⟨i + sz P⟩ ⟨e⟩ := by
  induction P generalizing i with
  | nil => cases R <;> simp [Pos.Raw.extract.go₁, Pos.Raw.extract.go₂, sz]
  | cons a P ih =>
    simp only [List.cons_append, Pos.Raw.extract.go₁]
    rw [if_neg]
    · have e1 : (⟨i⟩ : Pos.Raw) + a = ⟨i + a.utf8Size⟩ := rfl
      have e2 : i + sz (a :: P) = i + a.utf8Size + sz P := by rw [sz_cons]; omega
      rw [e1, e2, ih]
    · intro h
      have h' := congrArg Pos.Raw.byteIdx h
      have := Char.utf8Size_pos a
      simp [sz_cons] at h'
      omega

private theorem extract_at (P Q R : List Char) :
    Pos.Raw.extract (String.ofList (P ++ Q ++ R)) ⟨sz P⟩ ⟨sz (P ++ Q)⟩ = String.ofList Q := by
  unfold Pos.Raw.extract
  simp only [String.toList_ofList]
  by_cases hQ : Q = []
  · subst hQ; simp [sz]
  · have : 0 < sz Q := by
      cases Q with
      | nil => exact absurd rfl hQ
      | cons q Q => rw [sz_cons]; have := Char.utf8Size_pos q; omega
    rw [if_neg (by simp [sz_append]; omega)]
    have h1 := go1_eq P (Q ++ R) 0 (sz (P ++ Q))
    rw [List.append_assoc]
    simp only [Nat.zero_add] at h1
    rw [show (0 : Pos.Raw) = ⟨0⟩ from rfl, h1]
    have h2 := go2_eq Q R (sz P)
    rw [sz_append]
    rw [h2]

private theorem sep_get : Pos.Raw.get "#" (0 : Pos.Raw) = '#' := by decide
private theorem sep_next : Pos.Raw.next "#" (0 : Pos.Raw) = ⟨1⟩ := by decide
private theorem sep_atEnd : Pos.Raw.atEnd "#" (⟨1⟩ : Pos.Raw) = true := by decide

private theorem aux_nil (P Q : List Char) (r : List String) :
    String.splitOnAux (String.ofList (P ++ Q)) "#" ⟨sz P⟩ ⟨sz (P ++ Q)⟩ 0 r
      = (String.ofList Q :: r).reverse := by
  rw [String.splitOnAux]
  have hend : Pos.Raw.atEnd (String.ofList (P ++ Q)) ⟨sz (P ++ Q)⟩ = true := by
    simp [Pos.Raw.atEnd, size_eq, sz_append]
  rw [if_pos hend]
  have := extract_at P Q []
  simp only [List.append_nil] at this
  rw [this]

private theorem aux_cons (P Q : List Char) (c : Char) (R : List Char) (r : List String) :
    String.splitOnAux (String.ofList (P ++ Q ++ c :: R)) "#" ⟨sz P⟩ ⟨sz (P ++ Q)⟩ 0 r
      = if c = '#' then
          String.splitOnAux (String.ofList (P ++ Q ++ c :: R)) "#" ⟨sz (P ++ Q ++ [c])⟩ ⟨sz (P ++ Q ++ [c])⟩ 0
            (String.ofList Q :: r)
        else
          String.splitOnAux (String.ofList (P ++ Q ++ c :: R)) "#" ⟨sz P⟩ ⟨sz (P ++ Q ++ [c])⟩ 0 r := by
  rw [String.splitOnAux]
  have hend : Pos.Raw.atEnd (String.ofList (P ++ Q ++ c :: R)) ⟨sz (P ++ Q)⟩ = false := by
    have := Char.utf8Size_pos c
    simp only [Pos.Raw.atEnd, size_eq, sz_append, sz_cons, decide_eq_false_iff_not, ge_iff_le, not_le]
    omega
  rw [if_neg (by rw [hend]; simp)]
  rw [get_at P Q c R, sep_get]
  have hnext : Pos.Raw.next (String.ofList (P ++ Q ++ c :: R)) ⟨sz (P ++ Q)⟩ = ⟨sz (P ++ Q ++ [c])⟩ := by
    unfold Pos.Raw.next
    rw [get_at P Q c R]
    have hs : sz (P ++ Q ++ [c]) = sz (P ++ Q) + c.utf8Size := by
      simp [sz_append, sz_cons, sz_nil]; omega
    rw [hs]
    rfl
  have hun : (⟨sz (P ++ Q ++ ['#'])⟩ : Pos.Raw).unoffsetBy ⟨1⟩ = ⟨sz (P ++ Q)⟩ := by
    apply Pos.Raw.ext
    simp [Pos.Raw.byteIdx_unoffsetBy, sz_append, sz_cons, sz_nil]
    have : ('#' : Char).utf8Size = 1 := by decide
    omega
  by_cases hc : c = '#'
  · subst hc
    simp only [beq_self_eq_true, if_true]
    rw [sep_next, sep_atEnd, hnext, if_pos rfl, hun, extract_at P Q ('#' :: R)]
  · have hb : (c == '#') = false := by simpa using hc
    simp only [hb, Bool.false_eq_true, if_false, hc]
    rw [Pos.Raw.unoffsetBy_zero, hnext]

private theorem aux_main (R : List Char) : ∀ (P Q : List Char) (r : List String),
    (∀ x ∈ Q, x ≠ '#') →
    String.splitOnAux (String.ofList (P ++ Q ++ R)) "#" ⟨sz P⟩ ⟨sz (P ++ Q)⟩ 0 r
      = r.reverse ++ ((Q ++ R).splitOnP (· == '#')).map String.ofList := by
  induction R with
  | nil =>
    intro P Q r hQ
    rw [List.append_nil, aux_nil, List.append_nil]
    rw [List.splitOnP_eq_singleton (by simpa using hQ)]
    simp
  | cons c R ih =>
    intro P Q r hQ
    rw [aux_cons]
    by_cases hc : c = '#'
    · subst hc
      simp only [if_true]
      have h := ih (P ++ Q ++ ['#']) [] (String.ofList Q :: r) (by simp)
      simp only [List.append_nil] at h
      rw [show P ++ Q ++ '#' :: R = P ++ Q ++ ['#'] ++ R by simp, h]
      rw [show (Q ++ '#' :: R) = Q ++ '#' :: R from rfl,
        List.splitOnP_append_cons_of_forall_mem (by simpa using hQ) '#' (by simp) R]
      simp
    · rw [if_neg hc]
      have hQ' : ∀ x ∈ Q ++ [c], x ≠ '#' := by
        intro x hx
        rcases List.mem_append.mp hx with h | h
        · exact hQ x h
        · simp at h; subst h; exact hc
      have h := ih P (Q ++ [c]) r hQ'
      rw [show P ++ Q ++ c :: R = P ++ (Q ++ [c]) ++ R by simp,
        show P ++ Q ++ [c] = P ++ (Q ++ [c]) by simp, h]
      simp

end SplitOnHash

open SplitOnHash in
/-- Splitting `payload ++ "#" ++ checksum` at `"#"` yields exactly the two
parts when neither contains `#`. -/
theorem splitOn_hash_append (payload checksum : String)
    (h1 : ¬ payload.toList.contains '#') (h2 : ¬ checksum.toList.contains '#') :
    (payload ++ "#" ++ checksum).splitOn "#" = [payload, checksum] := by
  have hp : ∀ x ∈ payload.toList, x ≠ '#' := by
    intro x hx hxe; subst hxe; exact h1 (by simpa using hx)
  have hc : ∀ x ∈ checksum.toList, x ≠ '#' := by
    intro x hx hxe; subst hxe; exact h2 (by simpa using hx)
  have hs : payload ++ "#" ++ checksum
      = String.ofList ([] ++ [] ++ (payload.toList ++ '#' :: checksum.toList)) := by
    apply String.toList_injective
    simp
  unfold String.splitOn
  rw [if_neg (by decide), hs]
  have h := aux_main (payload.toList ++ '#' :: checksum.toList) [] [] [] (by simp)
  refine Eq.trans h ?_
  simp only [List.reverse_nil, List.nil_append]
  rw [List.splitOnP_append_cons_of_forall_mem (by simpa using hp) '#' (by simp),
    List.splitOnP_eq_singleton (by simpa using hc)]
  simp

/-! ## Checksum gate rejections (`DESC-005`, `DESC-008`, `DESC-009`) -/

/-- **DESC-005 (guarded form).** When the payload is valid, `AddChecksum`
appends `#` and an eight-character checksum, so the result is nine
characters longer than the payload and its suffix is the computed
checksum. -/
theorem addChecksum_length_of_valid (payload : String)
    (h : descriptorChecksum payload ≠ "") :
    (addChecksum payload).length = payload.length + 9 ∧
      (addChecksum payload).toList.drop (payload.length + 1) =
        (descriptorChecksum payload).toList := by
  have h8 : (descriptorChecksum payload).length = 8 := by
    unfold descriptorChecksum at h ⊢
    split at h
    · exact absurd rfl h
    · simp
  rw [addChecksum_eq]
  have hl : (payload ++ "#" ++ descriptorChecksum payload).toList =
      payload.toList ++ '#' :: (descriptorChecksum payload).toList := by simp
  have hp : payload.toList.length = payload.length := String.length_toList
  have hd : (descriptorChecksum payload).toList.length = 8 := by
    rw [String.length_toList]; exact h8
  have hlen : (payload ++ "#" ++ descriptorChecksum payload).length =
      payload.length + 9 := by
    rw [← String.length_toList, hl]
    simp only [List.length_append, List.length_cons, hd, hp]
  refine ⟨hlen, ?_⟩
  rw [hl, show payload.length + 1 = (payload.toList ++ ['#']).length by simp [hp]]
  simp

/-- **DESC-008.** With no checksum-separator inside either part, a checksum
whose length is not eight is rejected with `checksumLength`. -/
theorem checkChecksum_checksumLength (payload checksum : String)
    (h1 : ¬ payload.toList.contains '#') (h2 : ¬ checksum.toList.contains '#')
    (h3 : checksum.length ≠ 8) :
    checkChecksum (payload ++ "#" ++ checksum) false =
      .error (DescriptorError.checksumLength checksum.length) := by
  unfold checkChecksum
  simp [splitOn_hash_append payload checksum h1 h2, h3]

/-- `DESC-008`, parser level: no descriptor is returned. -/
theorem parse_checksumLength (payload checksum : String)
    (h1 : ¬ payload.toList.contains '#') (h2 : ¬ checksum.toList.contains '#')
    (h3 : checksum.length ≠ 8) :
    parse (payload ++ "#" ++ checksum) =
      .error (DescriptorError.checksumLength checksum.length) := by
  unfold parse parseWithChecksum
  rw [checkChecksum_checksumLength payload checksum h1 h2 h3]

/-- **DESC-009.** An eight-character checksum that differs from the computed
checksum of a valid payload is rejected with `checksumMismatch`. -/
theorem checkChecksum_mismatch (payload checksum : String)
    (h1 : ¬ payload.toList.contains '#') (h2 : ¬ checksum.toList.contains '#')
    (h8 : checksum.length = 8) (hc : descriptorChecksum payload ≠ "")
    (hne : checksum ≠ descriptorChecksum payload) :
    checkChecksum (payload ++ "#" ++ checksum) false =
      .error (DescriptorError.checksumMismatch checksum (descriptorChecksum payload)) := by
  unfold checkChecksum
  have hemp : (descriptorChecksum payload).isEmpty = false := by
    cases hs : (descriptorChecksum payload).isEmpty
    · rfl
    · exact absurd (String.isEmpty_iff.mp hs) hc
  simp [splitOn_hash_append payload checksum h1 h2, h8, hemp, hne]

/-- `DESC-009`, parser level: no descriptor is returned. -/
theorem parse_checksumMismatch (payload checksum : String)
    (h1 : ¬ payload.toList.contains '#') (h2 : ¬ checksum.toList.contains '#')
    (h8 : checksum.length = 8) (hc : descriptorChecksum payload ≠ "")
    (hne : checksum ≠ descriptorChecksum payload) :
    parse (payload ++ "#" ++ checksum) =
      .error (DescriptorError.checksumMismatch checksum (descriptorChecksum payload)) := by
  unfold parse parseWithChecksum
  rw [checkChecksum_mismatch payload checksum h1 h2 h8 hc hne]

end BitcoinProofs.Wallet.Desc
