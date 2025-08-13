;; Incident Reports Contract
;; Manages accident reports, damage assessments, and insurance claims

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u300))
(define-constant ERR-VEHICLE-NOT-FOUND (err u301))
(define-constant ERR-INCIDENT-NOT-FOUND (err u302))
(define-constant ERR-INVALID-INPUT (err u303))
(define-constant ERR-INVALID-SEVERITY (err u304))

;; Data Variables
(define-data-var contract-admin principal CONTRACT-OWNER)
(define-data-var incident-counter uint u0)

;; Data Maps
(define-map incident-reports
  { incident-id: uint }
  {
    vin: (string-ascii 17),
    reporter: principal,
    incident-type: (string-ascii 50),
    severity: uint, ;; 1-5 scale
    description: (string-ascii 1000),
    location: (string-ascii 200),
    incident-date: uint,
    report-date: uint,
    mileage: uint,
    estimated-damage-cost: uint,
    police-report-number: (optional (string-ascii 50)),
    insurance-claim-number: (optional (string-ascii 50)),
    other-parties: (string-ascii 500),
    photo-hashes: (list 5 (string-ascii 64)),
    is-resolved: bool,
    resolution-notes: (optional (string-ascii 500))
  }
)

(define-map vehicle-incident-history
  { vin: (string-ascii 17), incident-index: uint }
  { incident-id: uint }
)

(define-map vehicle-incident-counter
  { vin: (string-ascii 17) }
  { count: uint }
)

(define-map insurance-claims
  { claim-id: (string-ascii 50) }
  {
    incident-id: uint,
    insurance-company: (string-ascii 100),
    claim-amount: uint,
    claim-status: (string-ascii 20),
    adjuster: (optional principal),
    settlement-amount: (optional uint),
    claim-date: uint,
    resolution-date: (optional uint)
  }
)

(define-map authorized-reporters
  { reporter: principal }
  { authorized: bool, reporter-type: (string-ascii 50) }
)

;; Private Functions
(define-private (is-valid-severity (severity uint))
  ;; Fixed HTML entity &lt;= to proper Clarity syntax <=
  (and (>= severity u1) (<= severity u5))
)

(define-private (is-authorized-reporter (reporter principal))
  (or
    (is-eq reporter (var-get contract-admin))
    (default-to false (get authorized (map-get? authorized-reporters { reporter: reporter })))
  )
)

;; Public Functions

;; Report an incident
(define-public (report-incident
  (vin (string-ascii 17))
  (incident-type (string-ascii 50))
  (severity uint)
  (description (string-ascii 1000))
  (location (string-ascii 200))
  (incident-date uint)
  (mileage uint)
  (estimated-damage-cost uint)
  (police-report-number (optional (string-ascii 50)))
  (other-parties (string-ascii 500))
  (photo-hashes (list 5 (string-ascii 64))))
  (let (
    (incident-id (+ (var-get incident-counter) u1))
    (vehicle-incident-count (default-to u0 (get count (map-get? vehicle-incident-counter { vin: vin }))))
  )
    (asserts! (is-authorized-reporter tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-valid-severity severity) ERR-INVALID-SEVERITY)
    (asserts! (> (len incident-type) u0) ERR-INVALID-INPUT)
    (asserts! (> (len description) u0) ERR-INVALID-INPUT)

    ;; Create incident report
    (map-set incident-reports
      { incident-id: incident-id }
      {
        vin: vin,
        reporter: tx-sender,
        incident-type: incident-type,
        severity: severity,
        description: description,
        location: location,
        incident-date: incident-date,
        report-date: block-height,
        mileage: mileage,
        estimated-damage-cost: estimated-damage-cost,
        police-report-number: police-report-number,
        insurance-claim-number: none,
        other-parties: other-parties,
        photo-hashes: photo-hashes,
        is-resolved: false,
        resolution-notes: none
      }
    )

    ;; Link incident to vehicle
    (map-set vehicle-incident-history
      { vin: vin, incident-index: (+ vehicle-incident-count u1) }
      { incident-id: incident-id }
    )

    ;; Update counters
    (var-set incident-counter incident-id)
    (map-set vehicle-incident-counter
      { vin: vin }
      { count: (+ vehicle-incident-count u1) }
    )

    (ok incident-id)
  )
)

;; File insurance claim
(define-public (file-insurance-claim
  (incident-id uint)
  (claim-id (string-ascii 50))
  (insurance-company (string-ascii 100))
  (claim-amount uint))
  (let (
    (incident-data (unwrap! (map-get? incident-reports { incident-id: incident-id }) ERR-INCIDENT-NOT-FOUND))
  )
    (asserts! (or (is-eq tx-sender (get reporter incident-data))
                  (is-eq tx-sender (var-get contract-admin))) ERR-NOT-AUTHORIZED)
    (asserts! (> (len claim-id) u0) ERR-INVALID-INPUT)
    (asserts! (> claim-amount u0) ERR-INVALID-INPUT)

    ;; Create insurance claim record
    (map-set insurance-claims
      { claim-id: claim-id }
      {
        incident-id: incident-id,
        insurance-company: insurance-company,
        claim-amount: claim-amount,
        claim-status: "FILED",
        adjuster: none,
        settlement-amount: none,
        claim-date: block-height,
        resolution-date: none
      }
    )

    ;; Update incident with claim number
    (map-set incident-reports
      { incident-id: incident-id }
      (merge incident-data { insurance-claim-number: (some claim-id) })
    )

    (ok true)
  )
)

;; Update claim status
(define-public (update-claim-status
  (claim-id (string-ascii 50))
  (new-status (string-ascii 20))
  (settlement-amount (optional uint))
  (adjuster (optional principal)))
  (let (
    (claim-data (unwrap! (map-get? insurance-claims { claim-id: claim-id }) ERR-INCIDENT-NOT-FOUND))
  )
    (asserts! (is-authorized-reporter tx-sender) ERR-NOT-AUTHORIZED)

    (map-set insurance-claims
      { claim-id: claim-id }
      (merge claim-data {
        claim-status: new-status,
        settlement-amount: settlement-amount,
        adjuster: adjuster,
        resolution-date: (if (is-eq new-status "SETTLED") (some block-height) none)
      })
    )

    (ok true)
  )
)

;; Resolve incident
(define-public (resolve-incident (incident-id uint) (resolution-notes (string-ascii 500)))
  (let (
    (incident-data (unwrap! (map-get? incident-reports { incident-id: incident-id }) ERR-INCIDENT-NOT-FOUND))
  )
    (asserts! (or (is-eq tx-sender (get reporter incident-data))
                  (is-eq tx-sender (var-get contract-admin))) ERR-NOT-AUTHORIZED)

    (map-set incident-reports
      { incident-id: incident-id }
      (merge incident-data {
        is-resolved: true,
        resolution-notes: (some resolution-notes)
      })
    )

    (ok true)
  )
)

;; Authorize reporter
(define-public (authorize-reporter (reporter principal) (reporter-type (string-ascii 50)))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-NOT-AUTHORIZED)

    (map-set authorized-reporters
      { reporter: reporter }
      { authorized: true, reporter-type: reporter-type }
    )

    (ok true)
  )
)

;; Read-only functions

;; Get incident report
(define-read-only (get-incident-report (incident-id uint))
  (map-get? incident-reports { incident-id: incident-id })
)

;; Get vehicle incident history
(define-read-only (get-vehicle-incident-history (vin (string-ascii 17)) (incident-index uint))
  (match (map-get? vehicle-incident-history { vin: vin, incident-index: incident-index })
    history-entry (map-get? incident-reports { incident-id: (get incident-id history-entry) })
    none
  )
)

;; Get vehicle incident count
(define-read-only (get-vehicle-incident-count (vin (string-ascii 17)))
  (default-to u0 (get count (map-get? vehicle-incident-counter { vin: vin })))
)

;; Get insurance claim
(define-read-only (get-insurance-claim (claim-id (string-ascii 50)))
  (map-get? insurance-claims { claim-id: claim-id })
)

;; Check if reporter is authorized
(define-read-only (is-reporter-authorized (reporter principal))
  (is-authorized-reporter reporter)
)

;; Get vehicle damage history summary
(define-read-only (get-damage-summary (vin (string-ascii 17)))
  (let (
    (incident-count (get-vehicle-incident-count vin))
  )
    ;; In a real implementation, we would calculate total damage costs
    ;; For now, return basic info
    {
      total-incidents: incident-count,
      estimated-total-damage: u0, ;; Would be calculated from all incidents
      has-major-accidents: false ;; Would check for severity >= 4
    }
  )
)
