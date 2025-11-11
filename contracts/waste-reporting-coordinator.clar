;; Waste Reporting Coordinator Contract
;; Prepare annual reports, determine generator status, submit EPA notifications, track waste volumes, and ensure regulatory compliance

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-invalid-volume (err u105))
(define-constant err-threshold-exceeded (err u106))

;; Generator status types
(define-constant status-vsqg u1) ;; Very Small Quantity Generator (< 100 kg/month)
(define-constant status-sqg u2)  ;; Small Quantity Generator (100-1000 kg/month)
(define-constant status-lqg u3)  ;; Large Quantity Generator (> 1000 kg/month)

;; Report status
(define-constant report-draft u0)
(define-constant report-submitted u1)
(define-constant report-approved u2)
(define-constant report-rejected u3)

;; Notification types
(define-constant notification-annual u1)
(define-constant notification-status-change u2)
(define-constant notification-incident u3)

;; Data Variables
(define-data-var total-generators uint u0)
(define-data-var total-reports uint u0)
(define-data-var total-notifications uint u0)
(define-data-var vsqg-threshold uint u100)    ;; kg per month
(define-data-var sqg-threshold uint u1000)    ;; kg per month

;; Data Maps
(define-map generators
    { generator-id: principal }
    {
        facility-name: (string-ascii 100),
        epa-id: (string-ascii 20),
        generator-status: uint,
        active: bool,
        total-waste-ytd: uint,
        last-report-block: uint,
        compliance-status: bool
    }
)

(define-map annual-reports
    { report-id: uint }
    {
        generator-id: principal,
        report-year: uint,
        total-waste-volume: uint,
        status: uint,
        submission-block: uint,
        approval-block: uint,
        approver: principal,
        notes: (string-ascii 200)
    }
)

(define-map waste-streams
    { generator-id: principal, waste-code: (string-ascii 10) }
    {
        waste-name: (string-ascii 50),
        total-volume: uint,
        last-updated: uint
    }
)

(define-map epa-notifications
    { notification-id: uint }
    {
        generator-id: principal,
        notification-type: uint,
        submission-block: uint,
        confirmed: bool,
        confirmation-block: uint,
        details: (string-ascii 150)
    }
)

(define-map monthly-volumes
    { generator-id: principal, year: uint, month: uint }
    {
        total-volume: uint,
        reported: bool
    }
)

;; Generator Management Functions

(define-public (register-generator
    (generator-id principal)
    (facility-name (string-ascii 100))
    (epa-id (string-ascii 20))
)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (is-none (map-get? generators { generator-id: generator-id })) err-already-exists)
        
        (map-set generators
            { generator-id: generator-id }
            {
                facility-name: facility-name,
                epa-id: epa-id,
                generator-status: status-vsqg,
                active: true,
                total-waste-ytd: u0,
                last-report-block: u0,
                compliance-status: true
            }
        )
        (var-set total-generators (+ (var-get total-generators) u1))
        (ok true)
    )
)

(define-public (update-generator-status (generator-id principal) (new-status uint))
    (let
        (
            (gen-data (unwrap! (map-get? generators { generator-id: generator-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (and (>= new-status status-vsqg) (<= new-status status-lqg)) err-invalid-status)
        
        (map-set generators
            { generator-id: generator-id }
            (merge gen-data { generator-status: new-status })
        )
        (ok true)
    )
)

;; Waste Tracking Functions

(define-public (record-waste-volume
    (generator-id principal)
    (waste-code (string-ascii 10))
    (waste-name (string-ascii 50))
    (volume uint)
    (year uint)
    (month uint)
)
    (let
        (
            (gen-data (unwrap! (map-get? generators { generator-id: generator-id }) err-not-found))
            (stream-data (default-to
                { waste-name: waste-name, total-volume: u0, last-updated: u0 }
                (map-get? waste-streams { generator-id: generator-id, waste-code: waste-code })
            ))
            (monthly-data (default-to
                { total-volume: u0, reported: false }
                (map-get? monthly-volumes { generator-id: generator-id, year: year, month: month })
            ))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-eq tx-sender generator-id)) err-unauthorized)
        (asserts! (get active gen-data) err-unauthorized)
        (asserts! (> volume u0) err-invalid-volume)
        
        ;; Update waste stream totals
        (map-set waste-streams
            { generator-id: generator-id, waste-code: waste-code }
            {
                waste-name: waste-name,
                total-volume: (+ (get total-volume stream-data) volume),
                last-updated: block-height
            }
        )
        
        ;; Update monthly volumes
        (map-set monthly-volumes
            { generator-id: generator-id, year: year, month: month }
            {
                total-volume: (+ (get total-volume monthly-data) volume),
                reported: false
            }
        )
        
        ;; Update generator YTD total
        (map-set generators
            { generator-id: generator-id }
            (merge gen-data { total-waste-ytd: (+ (get total-waste-ytd gen-data) volume) })
        )
        
        (ok true)
    )
)

;; Report Management Functions

(define-public (submit-annual-report
    (report-id uint)
    (generator-id principal)
    (report-year uint)
    (total-waste-volume uint)
    (notes (string-ascii 200))
)
    (let
        (
            (gen-data (unwrap! (map-get? generators { generator-id: generator-id }) err-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-eq tx-sender generator-id)) err-unauthorized)
        (asserts! (is-none (map-get? annual-reports { report-id: report-id })) err-already-exists)
        (asserts! (> total-waste-volume u0) err-invalid-volume)
        
        (map-set annual-reports
            { report-id: report-id }
            {
                generator-id: generator-id,
                report-year: report-year,
                total-waste-volume: total-waste-volume,
                status: report-submitted,
                submission-block: block-height,
                approval-block: u0,
                approver: contract-owner,
                notes: notes
            }
        )
        
        (map-set generators
            { generator-id: generator-id }
            (merge gen-data { last-report-block: block-height })
        )
        
        (var-set total-reports (+ (var-get total-reports) u1))
        (ok true)
    )
)

(define-public (approve-report (report-id uint))
    (let
        (
            (report-data (unwrap! (map-get? annual-reports { report-id: report-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (is-eq (get status report-data) report-submitted) err-invalid-status)
        
        (ok (map-set annual-reports
            { report-id: report-id }
            (merge report-data {
                status: report-approved,
                approval-block: block-height,
                approver: tx-sender
            })
        ))
    )
)

(define-public (reject-report (report-id uint) (reason (string-ascii 200)))
    (let
        (
            (report-data (unwrap! (map-get? annual-reports { report-id: report-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (is-eq (get status report-data) report-submitted) err-invalid-status)
        
        (ok (map-set annual-reports
            { report-id: report-id }
            (merge report-data {
                status: report-rejected,
                notes: reason
            })
        ))
    )
)

;; EPA Notification Functions

(define-public (submit-epa-notification
    (notification-id uint)
    (generator-id principal)
    (notification-type uint)
    (details (string-ascii 150))
)
    (let
        (
            (gen-data (unwrap! (map-get? generators { generator-id: generator-id }) err-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-eq tx-sender generator-id)) err-unauthorized)
        (asserts! (is-none (map-get? epa-notifications { notification-id: notification-id })) err-already-exists)
        (asserts! (and (>= notification-type notification-annual) (<= notification-type notification-incident)) err-invalid-status)
        
        (map-set epa-notifications
            { notification-id: notification-id }
            {
                generator-id: generator-id,
                notification-type: notification-type,
                submission-block: block-height,
                confirmed: false,
                confirmation-block: u0,
                details: details
            }
        )
        
        (var-set total-notifications (+ (var-get total-notifications) u1))
        (ok true)
    )
)

(define-public (confirm-epa-notification (notification-id uint))
    (let
        (
            (notif-data (unwrap! (map-get? epa-notifications { notification-id: notification-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (not (get confirmed notif-data)) err-invalid-status)
        
        (ok (map-set epa-notifications
            { notification-id: notification-id }
            (merge notif-data {
                confirmed: true,
                confirmation-block: block-height
            })
        ))
    )
)

;; Compliance Functions

(define-public (calculate-generator-status (generator-id principal) (monthly-avg uint))
    (let
        (
            (gen-data (unwrap! (map-get? generators { generator-id: generator-id }) err-not-found))
            (new-status (if (< monthly-avg (var-get vsqg-threshold))
                status-vsqg
                (if (< monthly-avg (var-get sqg-threshold))
                    status-sqg
                    status-lqg
                )
            ))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        (map-set generators
            { generator-id: generator-id }
            (merge gen-data { generator-status: new-status })
        )
        (ok new-status)
    )
)

(define-public (set-compliance-status (generator-id principal) (compliant bool))
    (let
        (
            (gen-data (unwrap! (map-get? generators { generator-id: generator-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        (ok (map-set generators
            { generator-id: generator-id }
            (merge gen-data { compliance-status: compliant })
        ))
    )
)

;; Read-Only Functions

(define-read-only (get-generator (generator-id principal))
    (map-get? generators { generator-id: generator-id })
)

(define-read-only (get-annual-report (report-id uint))
    (map-get? annual-reports { report-id: report-id })
)

(define-read-only (get-waste-stream (generator-id principal) (waste-code (string-ascii 10)))
    (map-get? waste-streams { generator-id: generator-id, waste-code: waste-code })
)

(define-read-only (get-epa-notification (notification-id uint))
    (map-get? epa-notifications { notification-id: notification-id })
)

(define-read-only (get-monthly-volume (generator-id principal) (year uint) (month uint))
    (map-get? monthly-volumes { generator-id: generator-id, year: year, month: month })
)

(define-read-only (get-total-generators)
    (ok (var-get total-generators))
)

(define-read-only (get-total-reports)
    (ok (var-get total-reports))
)

(define-read-only (get-total-notifications)
    (ok (var-get total-notifications))
)

(define-read-only (get-vsqg-threshold)
    (ok (var-get vsqg-threshold))
)

(define-read-only (get-sqg-threshold)
    (ok (var-get sqg-threshold))
)

