;; Thermal Metrics Contract
;; Monitors surface temperature data to quantify urban heat island reduction

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u300))
(define-constant err-not-found (err u301))
(define-constant err-unauthorized (err u302))
(define-constant err-invalid-temperature (err u303))
(define-constant err-monitor-inactive (err u304))

;; Temperature bounds (in tenths of degrees Celsius)
(define-constant min-valid-temp -500)
(define-constant max-valid-temp 800)

;; Data Variables
(define-data-var monitor-counter uint u0)
(define-data-var measurement-counter uint u0)
(define-data-var total-cooling-benefit uint u0)

;; Data Maps
(define-map thermal-monitors
  { monitor-id: uint }
  {
    installation-id: uint,
    monitor-type: (string-ascii 50),
    operator: principal,
    status: (string-ascii 20),
    last-measurement: uint,
    total-measurements: uint,
    installed-at: uint
  }
)

(define-map temperature-measurements
  { measurement-id: uint }
  {
    monitor-id: uint,
    surface-temp: int,
    ambient-temp: int,
    control-surface-temp: int,
    cooling-degree: uint,
    timestamp: uint,
    block-recorded: uint,
    verified: bool
  }
)

(define-map monitor-latest-measurement
  { monitor-id: uint }
  { measurement-id: uint }
)

(define-map installation-monitors
  { installation-id: uint, index: uint }
  { monitor-id: uint }
)

(define-map installation-monitor-count
  { installation-id: uint }
  { count: uint }
)

(define-map authorized-operators
  { operator: principal }
  { authorized: bool }
)

(define-map thermal-statistics
  { monitor-id: uint }
  {
    avg-surface-temp: int,
    avg-cooling-degree: uint,
    max-cooling-benefit: uint,
    total-cooling-benefit: uint,
    measurement-count: uint,
    last-updated: uint
  }
)

;; Private Functions
(define-private (is-authorized (caller principal))
  (or
    (is-eq caller contract-owner)
    (default-to false (get authorized (map-get? authorized-operators { operator: caller })))
  )
)

(define-private (validate-temperature (temp int))
  (and
    (>= temp min-valid-temp)
    (<= temp max-valid-temp)
  )
)

(define-private (calculate-cooling-degree (surface-temp int) (control-temp int))
  (if (< surface-temp control-temp)
    (to-uint (- control-temp surface-temp))
    u0
  )
)

(define-private (update-thermal-stats
    (monitor-id uint)
    (surface-temp int)
    (cooling-degree uint)
  )
  (let
    (
      (current-stats (default-to
        {
          avg-surface-temp: surface-temp,
          avg-cooling-degree: u0,
          max-cooling-benefit: u0,
          total-cooling-benefit: u0,
          measurement-count: u0,
          last-updated: u0
        }
        (map-get? thermal-statistics { monitor-id: monitor-id })
      ))
      (count (get measurement-count current-stats))
      (new-count (+ count u1))
      (new-avg-temp (/ (+ (* (get avg-surface-temp current-stats) (to-int count)) surface-temp) (to-int new-count)))
      (new-avg-cooling (/ (+ (* (get avg-cooling-degree current-stats) count) cooling-degree) new-count))
    )
    (map-set thermal-statistics
      { monitor-id: monitor-id }
      {
        avg-surface-temp: new-avg-temp,
        avg-cooling-degree: new-avg-cooling,
        max-cooling-benefit: (if (> cooling-degree (get max-cooling-benefit current-stats))
          cooling-degree
          (get max-cooling-benefit current-stats)
        ),
        total-cooling-benefit: (+ (get total-cooling-benefit current-stats) cooling-degree),
        measurement-count: new-count,
        last-updated: stacks-block-height
      }
    )
    (ok true)
  )
)

;; Public Functions

;; Register a new thermal monitor
(define-public (register-monitor
    (installation-id uint)
    (monitor-type (string-ascii 50))
    (operator principal)
  )
  (let
    (
      (monitor-id (+ (var-get monitor-counter) u1))
      (current-count (default-to u0 (get count (map-get? installation-monitor-count { installation-id: installation-id }))))
    )
    (asserts! (is-authorized tx-sender) err-unauthorized)
    
    (map-set thermal-monitors
      { monitor-id: monitor-id }
      {
        installation-id: installation-id,
        monitor-type: monitor-type,
        operator: operator,
        status: "active",
        last-measurement: u0,
        total-measurements: u0,
        installed-at: stacks-block-height
      }
    )
    
    (map-set installation-monitors
      { installation-id: installation-id, index: current-count }
      { monitor-id: monitor-id }
    )
    
    (map-set installation-monitor-count
      { installation-id: installation-id }
      { count: (+ current-count u1) }
    )
    
    (var-set monitor-counter monitor-id)
    (ok monitor-id)
  )
)

;; Submit temperature measurement
(define-public (submit-measurement
    (monitor-id uint)
    (surface-temp int)
    (ambient-temp int)
    (control-surface-temp int)
  )
  (let
    (
      (monitor (unwrap! (map-get? thermal-monitors { monitor-id: monitor-id }) err-not-found))
      (measurement-id (+ (var-get measurement-counter) u1))
      (cooling-degree (calculate-cooling-degree surface-temp control-surface-temp))
    )
    (asserts! (is-eq (get operator monitor) tx-sender) err-unauthorized)
    (asserts! (is-eq (get status monitor) "active") err-monitor-inactive)
    (asserts! (validate-temperature surface-temp) err-invalid-temperature)
    (asserts! (validate-temperature ambient-temp) err-invalid-temperature)
    (asserts! (validate-temperature control-surface-temp) err-invalid-temperature)
    
    ;; Store measurement
    (map-set temperature-measurements
      { measurement-id: measurement-id }
      {
        monitor-id: monitor-id,
        surface-temp: surface-temp,
        ambient-temp: ambient-temp,
        control-surface-temp: control-surface-temp,
        cooling-degree: cooling-degree,
        timestamp: stacks-block-height,
        block-recorded: stacks-block-height,
        verified: false
      }
    )
    
    ;; Update latest measurement
    (map-set monitor-latest-measurement
      { monitor-id: monitor-id }
      { measurement-id: measurement-id }
    )
    
    ;; Update monitor
    (map-set thermal-monitors
      { monitor-id: monitor-id }
      (merge monitor {
        last-measurement: stacks-block-height,
        total-measurements: (+ (get total-measurements monitor) u1)
      })
    )
    
    ;; Update statistics
    (unwrap! (update-thermal-stats monitor-id surface-temp cooling-degree) err-not-found)
    
    ;; Update global cooling benefit
    (var-set total-cooling-benefit (+ (var-get total-cooling-benefit) cooling-degree))
    (var-set measurement-counter measurement-id)
    
    (ok measurement-id)
  )
)

;; Verify a measurement
(define-public (verify-measurement (measurement-id uint))
  (let
    (
      (measurement (unwrap! (map-get? temperature-measurements { measurement-id: measurement-id }) err-not-found))
    )
    (asserts! (is-authorized tx-sender) err-unauthorized)
    
    (map-set temperature-measurements
      { measurement-id: measurement-id }
      (merge measurement { verified: true })
    )
    (ok true)
  )
)

;; Update monitor status
(define-public (update-monitor-status (monitor-id uint) (new-status (string-ascii 20)))
  (let
    (
      (monitor (unwrap! (map-get? thermal-monitors { monitor-id: monitor-id }) err-not-found))
    )
    (asserts! (is-authorized tx-sender) err-unauthorized)
    
    (map-set thermal-monitors
      { monitor-id: monitor-id }
      (merge monitor { status: new-status })
    )
    (ok true)
  )
)

;; Authorize operator
(define-public (authorize-operator (operator principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-operators
      { operator: operator }
      { authorized: true }
    )
    (ok true)
  )
)

;; Revoke operator
(define-public (revoke-operator (operator principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-operators
      { operator: operator }
      { authorized: false }
    )
    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-monitor (monitor-id uint))
  (map-get? thermal-monitors { monitor-id: monitor-id })
)

(define-read-only (get-measurement (measurement-id uint))
  (map-get? temperature-measurements { measurement-id: measurement-id })
)

(define-read-only (get-latest-measurement (monitor-id uint))
  (match (map-get? monitor-latest-measurement { monitor-id: monitor-id })
    entry (map-get? temperature-measurements { measurement-id: (get measurement-id entry) })
    none
  )
)

(define-read-only (get-thermal-statistics (monitor-id uint))
  (map-get? thermal-statistics { monitor-id: monitor-id })
)

(define-read-only (get-installation-monitor (installation-id uint) (index uint))
  (map-get? installation-monitors { installation-id: installation-id, index: index })
)

(define-read-only (get-installation-monitor-count (installation-id uint))
  (ok (default-to u0 (get count (map-get? installation-monitor-count { installation-id: installation-id }))))
)

(define-read-only (get-total-monitors)
  (ok (var-get monitor-counter))
)

(define-read-only (get-total-measurements)
  (ok (var-get measurement-counter))
)

(define-read-only (get-total-cooling-benefit)
  (ok (var-get total-cooling-benefit))
)

;; title: thermal-metrics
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

