;; Learning Programs Contract
;; Coordinates community learning programs including workshops, study groups,
;; and skill-sharing sessions with scheduling and impact tracking

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-registered (err u202))
(define-constant err-program-full (err u203))
(define-constant err-unauthorized (err u204))
(define-constant err-invalid-status (err u205))
(define-constant err-not-registered (err u206))

;; Program status constants
(define-constant STATUS-SCHEDULED u1)
(define-constant STATUS-IN-PROGRESS u2)
(define-constant STATUS-COMPLETED u3)
(define-constant STATUS-CANCELLED u4)

;; Program type constants
(define-constant TYPE-WORKSHOP u1)
(define-constant TYPE-STUDY-GROUP u2)
(define-constant TYPE-SKILL-SHARE u3)
(define-constant TYPE-SEMINAR u4)

;; Data Variables
(define-data-var program-nonce uint u0)
(define-data-var session-nonce uint u0)
(define-data-var skill-match-nonce uint u0)

;; Data Maps
(define-map programs
  { program-id: uint }
  {
    title: (string-ascii 100),
    description: (string-ascii 500),
    program-type: uint,
    facilitator: principal,
    max-participants: uint,
    current-participants: uint,
    start-block: uint,
    end-block: uint,
    status: uint,
    skill-category: (string-ascii 50),
    created-at: uint
  }
)

(define-map program-participants
  { program-id: uint, participant: principal }
  {
    registered-at: uint,
    attendance-count: uint,
    completed: bool,
    feedback-rating: (optional uint)
  }
)

(define-map sessions
  { session-id: uint }
  {
    program-id: uint,
    session-number: uint,
    scheduled-block: uint,
    duration-blocks: uint,
    topic: (string-ascii 200),
    attendees: uint,
    completed: bool
  }
)

(define-map session-attendance
  { session-id: uint, participant: principal }
  { attended: bool, attended-at: uint }
)

(define-map facilitator-programs
  { facilitator: principal }
  { total-programs: uint, total-participants: uint, average-rating: uint }
)

(define-map user-skills
  { user: principal, skill: (string-ascii 50) }
  { proficiency-level: uint, willing-to-teach: bool, seeking-to-learn: bool }
)

(define-map skill-matches
  { match-id: uint }
  {
    skill: (string-ascii 50),
    teacher: principal,
    learner: principal,
    matched-at: uint,
    connection-made: bool
  }
)

;; Read-only functions
(define-read-only (get-program (program-id uint))
  (map-get? programs { program-id: program-id })
)

(define-read-only (get-session (session-id uint))
  (map-get? sessions { session-id: session-id })
)

(define-read-only (get-participant-info (program-id uint) (participant principal))
  (map-get? program-participants { program-id: program-id, participant: participant })
)

(define-read-only (get-facilitator-stats (facilitator principal))
  (default-to 
    { total-programs: u0, total-participants: u0, average-rating: u0 }
    (map-get? facilitator-programs { facilitator: facilitator })
  )
)

(define-read-only (get-user-skill (user principal) (skill (string-ascii 50)))
  (map-get? user-skills { user: user, skill: skill })
)

(define-read-only (get-skill-match (match-id uint))
  (map-get? skill-matches { match-id: match-id })
)

(define-read-only (is-program-available (program-id uint))
  (match (get-program program-id)
    program 
      (and 
        (is-eq (get status program) STATUS-SCHEDULED)
        (< (get current-participants program) (get max-participants program))
      )
    false
  )
)

;; Public functions
(define-public (create-program 
    (title (string-ascii 100))
    (description (string-ascii 500))
    (program-type uint)
    (max-participants uint)
    (start-block uint)
    (duration-blocks uint)
    (skill-category (string-ascii 50))
  )
  (let
    (
      (new-program-id (+ (var-get program-nonce) u1))
      (end-block (+ start-block duration-blocks))
    )
    (map-set programs
      { program-id: new-program-id }
      {
        title: title,
        description: description,
        program-type: program-type,
        facilitator: tx-sender,
        max-participants: max-participants,
        current-participants: u0,
        start-block: start-block,
        end-block: end-block,
        status: STATUS-SCHEDULED,
        skill-category: skill-category,
        created-at: stacks-block-height
      }
    )
    
    ;; Update facilitator stats
    (let
      (
        (current-stats (get-facilitator-stats tx-sender))
      )
      (map-set facilitator-programs
        { facilitator: tx-sender }
        (merge current-stats {
          total-programs: (+ (get total-programs current-stats) u1)
        })
      )
    )
    
    (var-set program-nonce new-program-id)
    (ok new-program-id)
  )
)

(define-public (register-for-program (program-id uint))
  (let
    (
      (program (unwrap! (get-program program-id) err-not-found))
      (existing-registration (get-participant-info program-id tx-sender))
    )
    (asserts! (is-none existing-registration) err-already-registered)
    (asserts! (is-eq (get status program) STATUS-SCHEDULED) err-invalid-status)
    (asserts! (< (get current-participants program) (get max-participants program)) err-program-full)
    
    ;; Register participant
    (map-set program-participants
      { program-id: program-id, participant: tx-sender }
      {
        registered-at: stacks-block-height,
        attendance-count: u0,
        completed: false,
        feedback-rating: none
      }
    )
    
    ;; Update program participant count
    (map-set programs
      { program-id: program-id }
      (merge program {
        current-participants: (+ (get current-participants program) u1)
      })
    )
    
    ;; Update facilitator stats
    (let
      (
        (facilitator (get facilitator program))
        (facilitator-stats (get-facilitator-stats facilitator))
      )
      (map-set facilitator-programs
        { facilitator: facilitator }
        (merge facilitator-stats {
          total-participants: (+ (get total-participants facilitator-stats) u1)
        })
      )
    )
    
    (ok true)
  )
)

(define-public (create-session (program-id uint) (session-number uint) (scheduled-block uint) (duration-blocks uint) (topic (string-ascii 200)))
  (let
    (
      (program (unwrap! (get-program program-id) err-not-found))
      (new-session-id (+ (var-get session-nonce) u1))
    )
    (asserts! (is-eq tx-sender (get facilitator program)) err-unauthorized)
    
    (map-set sessions
      { session-id: new-session-id }
      {
        program-id: program-id,
        session-number: session-number,
        scheduled-block: scheduled-block,
        duration-blocks: duration-blocks,
        topic: topic,
        attendees: u0,
        completed: false
      }
    )
    
    (var-set session-nonce new-session-id)
    (ok new-session-id)
  )
)

(define-public (mark-attendance (session-id uint) (participant principal))
  (let
    (
      (session (unwrap! (get-session session-id) err-not-found))
      (program-id (get program-id session))
      (program (unwrap! (get-program program-id) err-not-found))
      (participant-info (unwrap! (get-participant-info program-id participant) err-not-registered))
    )
    (asserts! (is-eq tx-sender (get facilitator program)) err-unauthorized)
    
    ;; Record attendance
    (map-set session-attendance
      { session-id: session-id, participant: participant }
      { attended: true, attended-at: stacks-block-height }
    )
    
    ;; Update session attendee count
    (map-set sessions
      { session-id: session-id }
      (merge session {
        attendees: (+ (get attendees session) u1)
      })
    )
    
    ;; Update participant attendance count
    (map-set program-participants
      { program-id: program-id, participant: participant }
      (merge participant-info {
        attendance-count: (+ (get attendance-count participant-info) u1)
      })
    )
    
    (ok true)
  )
)

(define-public (complete-program (program-id uint))
  (let
    (
      (program (unwrap! (get-program program-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get facilitator program)) err-unauthorized)
    (asserts! (or 
      (is-eq (get status program) STATUS-SCHEDULED)
      (is-eq (get status program) STATUS-IN-PROGRESS)
    ) err-invalid-status)
    
    (map-set programs
      { program-id: program-id }
      (merge program { status: STATUS-COMPLETED })
    )
    
    (ok true)
  )
)

(define-public (submit-feedback (program-id uint) (rating uint))
  (let
    (
      (program (unwrap! (get-program program-id) err-not-found))
      (participant-info (unwrap! (get-participant-info program-id tx-sender) err-not-registered))
    )
    (asserts! (is-eq (get status program) STATUS-COMPLETED) err-invalid-status)
    (asserts! (<= rating u5) err-invalid-status)
    (asserts! (>= rating u1) err-invalid-status)
    
    ;; Update participant feedback
    (map-set program-participants
      { program-id: program-id, participant: tx-sender }
      (merge participant-info {
        feedback-rating: (some rating),
        completed: true
      })
    )
    
    (ok true)
  )
)

(define-public (add-user-skill (skill (string-ascii 50)) (proficiency-level uint) (willing-to-teach bool) (seeking-to-learn bool))
  (begin
    (asserts! (<= proficiency-level u5) err-invalid-status)
    (asserts! (>= proficiency-level u1) err-invalid-status)
    
    (map-set user-skills
      { user: tx-sender, skill: skill }
      {
        proficiency-level: proficiency-level,
        willing-to-teach: willing-to-teach,
        seeking-to-learn: seeking-to-learn
      }
    )
    
    (ok true)
  )
)

(define-public (create-skill-match (skill (string-ascii 50)) (teacher principal) (learner principal))
  (let
    (
      (new-match-id (+ (var-get skill-match-nonce) u1))
      (teacher-skill (unwrap! (get-user-skill teacher skill) err-not-found))
      (learner-skill (get-user-skill learner skill))
    )
    (asserts! (get willing-to-teach teacher-skill) err-unauthorized)
    
    (map-set skill-matches
      { match-id: new-match-id }
      {
        skill: skill,
        teacher: teacher,
        learner: learner,
        matched-at: stacks-block-height,
        connection-made: false
      }
    )
    
    (var-set skill-match-nonce new-match-id)
    (ok new-match-id)
  )
)

(define-public (confirm-skill-match (match-id uint))
  (let
    (
      (skill-match (unwrap! (get-skill-match match-id) err-not-found))
    )
    (asserts! (or
      (is-eq tx-sender (get teacher skill-match))
      (is-eq tx-sender (get learner skill-match))
    ) err-unauthorized)
    
    (map-set skill-matches
      { match-id: match-id }
      (merge skill-match { connection-made: true })
    )
    
    (ok true)
  )
)

(define-public (start-program (program-id uint))
  (let
    (
      (program (unwrap! (get-program program-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get facilitator program)) err-unauthorized)
    (asserts! (is-eq (get status program) STATUS-SCHEDULED) err-invalid-status)
    
    (map-set programs
      { program-id: program-id }
      (merge program { status: STATUS-IN-PROGRESS })
    )
    
    (ok true)
  )
)

(define-public (cancel-program (program-id uint))
  (let
    (
      (program (unwrap! (get-program program-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get facilitator program)) err-unauthorized)
    (asserts! (is-eq (get status program) STATUS-SCHEDULED) err-invalid-status)
    
    (map-set programs
      { program-id: program-id }
      (merge program { status: STATUS-CANCELLED })
    )
    
    (ok true)
  )
)

;; title: learning-programs
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

