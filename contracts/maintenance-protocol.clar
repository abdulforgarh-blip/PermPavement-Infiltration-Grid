;; Maintenance Protocol Contract
;; Incentivizes proper maintenance activities for permeable pavement installations

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u500))
(define-constant err-not-found (err u501))
(define-constant err-unauthorized (err u502))
(define-constant err-invalid-data (err u503))
(define-constant err-already-completed (err u504))

;; Maintenance type constants
(define-constant maintenance-vacuum-sweeping u1)
(define-constant maintenance-permeability-test u2)
(define-constant maintenance-sediment-removal u3)
(define-constant maintenance-power-washing u4)
(define-constant maintenance-joint-sand-replacement u5)

;; Reward amounts (in credits)
(define-constant reward-vacuum-sweeping u10)
(define-constant reward-permeability-test u5)
(define-constant reward-sediment-removal u15)
(define-constant reward-power-washing u12)
(define-constant reward-joint-sand-replacement u8)

;; Data Variables
(define-data-var schedule-counter uint u0)
(define-data-var activity-counter uint u0)
(define-data-var total-rewards-distributed uint u0)

;; Data Maps
(define-map maintenance-schedules
  { schedule-id: uint }
  {
    installation-id: uint,
    maintenance-type: uint,
    frequency-days: uint,
    contractor: principal,
    last-completed: uint,
    next-due: uint,
    status: (string-ascii 20),
    created-at: uint
  }
)

(define-map maintenance-activities
  { activity-id: uint }
  {
    schedule-id: uint,
    installation-id: uint,
    maintenance-type: uint,
    contractor: principal,
    completion-date: uint,
    verified: bool,
    reward-amount: uint,
    reward-paid: bool,
    notes: (string-ascii 200)
  }
)

(define-map installation-schedules
  { installation-id: uint, index: uint }
  { schedule-id: uint }
)

(define-map installation-schedule-count
  { installation-id: uint }
  { count: uint }
)

(define-map contractor-activities
  { contractor: principal, index: uint }
  { activity-id: uint }
)

(define-map contractor-activity-count
  { contractor: principal }
  { count: uint }
)

(define-map authorized-verifiers
  { verifier: principal }
  { authorized: bool }
)

(define-map contractor-rewards
  { contractor: principal }
  {
    total-earned: uint,
    total-paid: uint,
    activities-completed: uint
  }
)

;; Private Functions
(define-private (is-authorized-verifier (caller principal))
  (or
    (is-eq caller contract-owner)
    (default-to false (get authorized (map-get? authorized-verifiers { verifier: caller })))
  )
)

(define-private (validate-maintenance-type (mtype uint))
  (or
    (is-eq mtype maintenance-vacuum-sweeping)
    (or
      (is-eq mtype maintenance-permeability-test)
      (or
        (is-eq mtype maintenance-sediment-removal)
        (or
          (is-eq mtype maintenance-power-washing)
          (is-eq mtype maintenance-joint-sand-replacement)
        )
      )
    )
  )
)

(define-private (calculate-reward (maintenance-type uint))
  (if (is-eq maintenance-type maintenance-vacuum-sweeping)
    reward-vacuum-sweeping
    (if (is-eq maintenance-type maintenance-permeability-test)
      reward-permeability-test
      (if (is-eq maintenance-type maintenance-sediment-removal)
        reward-sediment-removal
        (if (is-eq maintenance-type maintenance-power-washing)
          reward-power-washing
          reward-joint-sand-replacement
        )
      )
    )
  )
)

(define-private (calculate-next-due (current-block uint) (frequency-days uint))
  (+ current-block (* frequency-days u144))
)

;; Public Functions

;; Create maintenance schedule
(define-public (create-schedule
    (installation-id uint)
    (maintenance-type uint)
    (frequency-days uint)
    (contractor principal)
  )
  (let
    (
      (schedule-id (+ (var-get schedule-counter) u1))
      (current-count (default-to u0 (get count (map-get? installation-schedule-count { installation-id: installation-id }))))
    )
    (asserts! (is-authorized-verifier tx-sender) err-unauthorized)
    (asserts! (validate-maintenance-type maintenance-type) err-invalid-data)
    (asserts! (> frequency-days u0) err-invalid-data)
    
    (map-set maintenance-schedules
      { schedule-id: schedule-id }
      {
        installation-id: installation-id,
        maintenance-type: maintenance-type,
        frequency-days: frequency-days,
        contractor: contractor,
        last-completed: u0,
        next-due: (calculate-next-due stacks-block-height frequency-days),
        status: "active",
        created-at: stacks-block-height
      }
    )
    
    (map-set installation-schedules
      { installation-id: installation-id, index: current-count }
      { schedule-id: schedule-id }
    )
    
    (map-set installation-schedule-count
      { installation-id: installation-id }
      { count: (+ current-count u1) }
    )
    
    (var-set schedule-counter schedule-id)
    (ok schedule-id)
  )
)

;; Record maintenance activity
(define-public (record-activity
    (schedule-id uint)
    (notes (string-ascii 200))
  )
  (let
    (
      (schedule (unwrap! (map-get? maintenance-schedules { schedule-id: schedule-id }) err-not-found))
      (activity-id (+ (var-get activity-counter) u1))
      (contractor-count (default-to u0 (get count (map-get? contractor-activity-count { contractor: tx-sender }))))
      (reward-amount (calculate-reward (get maintenance-type schedule)))
    )
    (asserts! (is-eq (get contractor schedule) tx-sender) err-unauthorized)
    (asserts! (is-eq (get status schedule) "active") err-invalid-data)
    
    ;; Record activity
    (map-set maintenance-activities
      { activity-id: activity-id }
      {
        schedule-id: schedule-id,
        installation-id: (get installation-id schedule),
        maintenance-type: (get maintenance-type schedule),
        contractor: tx-sender,
        completion-date: stacks-block-height,
        verified: false,
        reward-amount: reward-amount,
        reward-paid: false,
        notes: notes
      }
    )
    
    ;; Update contractor tracking
    (map-set contractor-activities
      { contractor: tx-sender, index: contractor-count }
      { activity-id: activity-id }
    )
    
    (map-set contractor-activity-count
      { contractor: tx-sender }
      { count: (+ contractor-count u1) }
    )
    
    ;; Update schedule
    (map-set maintenance-schedules
      { schedule-id: schedule-id }
      (merge schedule {
        last-completed: stacks-block-height,
        next-due: (calculate-next-due stacks-block-height (get frequency-days schedule))
      })
    )
    
    (var-set activity-counter activity-id)
    (ok activity-id)
  )
)

;; Verify and approve reward
(define-public (verify-activity (activity-id uint))
  (let
    (
      (activity (unwrap! (map-get? maintenance-activities { activity-id: activity-id }) err-not-found))
      (contractor-reward (default-to
        { total-earned: u0, total-paid: u0, activities-completed: u0 }
        (map-get? contractor-rewards { contractor: (get contractor activity) })
      ))
    )
    (asserts! (is-authorized-verifier tx-sender) err-unauthorized)
    (asserts! (not (get verified activity)) err-already-completed)
    
    ;; Mark as verified and paid
    (map-set maintenance-activities
      { activity-id: activity-id }
      (merge activity { verified: true, reward-paid: true })
    )
    
    ;; Update contractor rewards
    (map-set contractor-rewards
      { contractor: (get contractor activity) }
      {
        total-earned: (+ (get total-earned contractor-reward) (get reward-amount activity)),
        total-paid: (+ (get total-paid contractor-reward) (get reward-amount activity)),
        activities-completed: (+ (get activities-completed contractor-reward) u1)
      }
    )
    
    ;; Update global counter
    (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) (get reward-amount activity)))
    
    (ok true)
  )
)

;; Update schedule status
(define-public (update-schedule-status (schedule-id uint) (new-status (string-ascii 20)))
  (let
    (
      (schedule (unwrap! (map-get? maintenance-schedules { schedule-id: schedule-id }) err-not-found))
    )
    (asserts! (is-authorized-verifier tx-sender) err-unauthorized)
    
    (map-set maintenance-schedules
      { schedule-id: schedule-id }
      (merge schedule { status: new-status })
    )
    (ok true)
  )
)

;; Authorize verifier
(define-public (authorize-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-verifiers
      { verifier: verifier }
      { authorized: true }
    )
    (ok true)
  )
)

;; Revoke verifier
(define-public (revoke-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-verifiers
      { verifier: verifier }
      { authorized: false }
    )
    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-schedule (schedule-id uint))
  (map-get? maintenance-schedules { schedule-id: schedule-id })
)

(define-read-only (get-activity (activity-id uint))
  (map-get? maintenance-activities { activity-id: activity-id })
)

(define-read-only (get-installation-schedule (installation-id uint) (index uint))
  (map-get? installation-schedules { installation-id: installation-id, index: index })
)

(define-read-only (get-installation-schedule-count (installation-id uint))
  (ok (default-to u0 (get count (map-get? installation-schedule-count { installation-id: installation-id }))))
)

(define-read-only (get-contractor-activity (contractor principal) (index uint))
  (map-get? contractor-activities { contractor: contractor, index: index })
)

(define-read-only (get-contractor-activity-count (contractor principal))
  (ok (default-to u0 (get count (map-get? contractor-activity-count { contractor: contractor }))))
)

(define-read-only (get-contractor-rewards (contractor principal))
  (map-get? contractor-rewards { contractor: contractor })
)

(define-read-only (get-total-schedules)
  (ok (var-get schedule-counter))
)

(define-read-only (get-total-activities)
  (ok (var-get activity-counter))
)

(define-read-only (get-total-rewards-distributed)
  (ok (var-get total-rewards-distributed))
)

;; title: maintenance-protocol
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

