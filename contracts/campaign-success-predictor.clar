;; campaign-success-predictor
;; Predict crowdfunding campaign success using performance analytics, optimize campaign strategies,
;; track engagement metrics, identify success factors, and maximize funding potential

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_CAMPAIGN_EXISTS (err u101))
(define-constant ERR_CAMPAIGN_NOT_FOUND (err u102))
(define-constant ERR_INVALID_PARAMETERS (err u103))
(define-constant ERR_CAMPAIGN_ENDED (err u104))
(define-constant ERR_INSUFFICIENT_DATA (err u105))
(define-constant MIN_FUNDING_GOAL u1000)
(define-constant MAX_FUNDING_GOAL u100000000)
(define-constant MIN_DURATION u1)
(define-constant MAX_DURATION u365)
(define-constant SUCCESS_THRESHOLD u75)
(define-constant ANALYTICS_WEIGHT u10)
(define-constant ENGAGEMENT_MULTIPLIER u5)

;; data maps and vars
(define-map campaigns 
    { campaign-id: (string-ascii 64) }
    {
        creator: principal,
        funding-goal: uint,
        current-funding: uint,
        duration-days: uint,
        start-block: uint,
        end-block: uint,
        category: (string-ascii 32),
        success-score: uint,
        is-active: bool,
        backer-count: uint,
        engagement-score: uint,
        marketing-spend: uint,
        social-mentions: uint,
        video-views: uint,
        update-frequency: uint
    }
)

(define-map campaign-analytics
    { campaign-id: (string-ascii 64) }
    {
        daily-funding: (list 30 uint),
        daily-backers: (list 30 uint),
        conversion-rate: uint,
        avg-pledge: uint,
        refund-rate: uint,
        completion-probability: uint,
        trend-score: uint,
        momentum-score: uint
    }
)

(define-map success-factors
    { category: (string-ascii 32) }
    {
        avg-success-rate: uint,
        optimal-goal-range: { min: uint, max: uint },
        best-duration: uint,
        key-metrics: (list 5 uint)
    }
)

(define-map creator-history
    { creator: principal }
    {
        total-campaigns: uint,
        successful-campaigns: uint,
        total-raised: uint,
        avg-success-rate: uint,
        reputation-score: uint
    }
)

(define-data-var total-campaigns uint u0)
(define-data-var successful-campaigns uint u0)
(define-data-var platform-fee-rate uint u250) ;; 2.5%
(define-data-var analytics-enabled bool true)

;; private functions
(define-private (calculate-success-score (funding-goal uint) (duration uint) (category (string-ascii 32)) (creator principal))
    (let (
        (base-score u50)
        (goal-factor (calculate-goal-factor funding-goal))
        (duration-factor (calculate-duration-factor duration))
        (category-factor (get-category-factor category))
        (creator-factor (get-creator-factor creator))
    )
        (+ base-score goal-factor duration-factor category-factor creator-factor)
    )
)

(define-private (calculate-goal-factor (goal uint))
    (if (<= goal u10000)
        u20
        (if (<= goal u50000)
            u15
            (if (<= goal u100000)
                u10
                u5
            )
        )
    )
)

(define-private (calculate-duration-factor (duration uint))
    (if (<= duration u30)
        u15
        (if (<= duration u60)
            u20
            (if (<= duration u90)
                u15
                u10
            )
        )
    )
)

(define-private (get-category-factor (category (string-ascii 32)))
    (match (map-get? success-factors { category: category })
        success-data (get avg-success-rate success-data)
        u10
    )
)

(define-private (get-creator-factor (creator principal))
    (match (map-get? creator-history { creator: creator })
        history (/ (get avg-success-rate history) u5)
        u0
    )
)

(define-private (update-campaign-analytics (campaign-id (string-ascii 64)) (funding-amount uint))
    (let (
        (campaign-data (unwrap! (map-get? campaigns { campaign-id: campaign-id }) (err u102)))
        (new-funding (+ (get current-funding campaign-data) funding-amount))
        (completion-rate (* (/ new-funding (get funding-goal campaign-data)) u100))
    )
        (map-set campaigns 
            { campaign-id: campaign-id }
            (merge campaign-data { current-funding: new-funding })
        )
        (ok completion-rate)
    )
)

(define-private (calculate-engagement-score (social-mentions uint) (video-views uint) (update-frequency uint))
    (+ 
        (/ social-mentions u10)
        (/ video-views u100)
        (* update-frequency u5)
    )
)

(define-private (predict-success-probability (campaign-id (string-ascii 64)))
    (match (map-get? campaigns { campaign-id: campaign-id })
        campaign
        (let (
            (completion-rate (* (/ (get current-funding campaign) (get funding-goal campaign)) u100))
            (time-remaining (- (get end-block campaign) block-height))
            (total-duration (- (get end-block campaign) (get start-block campaign)))
            (time-progress (* (/ (- total-duration time-remaining) total-duration) u100))
            (momentum (if (> time-progress u0) (/ completion-rate time-progress) u0))
        )
            (if (< (* momentum u100) u100) (* momentum u100) u100)
        )
        u0
    )
)

(define-private (is-campaign-owner (campaign-id (string-ascii 64)))
    (match (map-get? campaigns { campaign-id: campaign-id })
        campaign (is-eq tx-sender (get creator campaign))
        false
    )
)

;; public functions
(define-public (register-campaign 
    (campaign-id (string-ascii 64))
    (funding-goal uint)
    (duration-days uint)
    (category (string-ascii 32))
)
    (begin
        (asserts! (is-none (map-get? campaigns { campaign-id: campaign-id })) ERR_CAMPAIGN_EXISTS)
        (asserts! (and (>= funding-goal MIN_FUNDING_GOAL) (<= funding-goal MAX_FUNDING_GOAL)) ERR_INVALID_PARAMETERS)
        (asserts! (and (>= duration-days MIN_DURATION) (<= duration-days MAX_DURATION)) ERR_INVALID_PARAMETERS)
        
        (let (
            (end-block (+ block-height (* duration-days u144))) ;; assuming ~10 min blocks, 144 blocks per day
            (success-score (calculate-success-score funding-goal duration-days category tx-sender))
        )
            (map-set campaigns 
                { campaign-id: campaign-id }
                {
                    creator: tx-sender,
                    funding-goal: funding-goal,
                    current-funding: u0,
                    duration-days: duration-days,
                    start-block: block-height,
                    end-block: end-block,
                    category: category,
                    success-score: success-score,
                    is-active: true,
                    backer-count: u0,
                    engagement-score: u0,
                    marketing-spend: u0,
                    social-mentions: u0,
                    video-views: u0,
                    update-frequency: u0
                }
            )
            
            (map-set campaign-analytics
                { campaign-id: campaign-id }
                {
                    daily-funding: (list),
                    daily-backers: (list),
                    conversion-rate: u0,
                    avg-pledge: u0,
                    refund-rate: u0,
                    completion-probability: u0,
                    trend-score: u0,
                    momentum-score: u0
                }
            )
            
            (var-set total-campaigns (+ (var-get total-campaigns) u1))
            (ok success-score)
        )
    )
)

(define-public (update-campaign-metrics
    (campaign-id (string-ascii 64))
    (social-mentions uint)
    (video-views uint)
    (marketing-spend uint)
    (update-frequency uint)
)
    (let (
        (campaign-data (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR_CAMPAIGN_NOT_FOUND))
    )
        (asserts! (is-campaign-owner campaign-id) ERR_UNAUTHORIZED)
        (asserts! (get is-active campaign-data) ERR_CAMPAIGN_ENDED)
        
        (let (
            (engagement-score (calculate-engagement-score social-mentions video-views update-frequency))
        )
            (map-set campaigns 
                { campaign-id: campaign-id }
                (merge campaign-data {
                    engagement-score: engagement-score,
                    marketing-spend: marketing-spend,
                    social-mentions: social-mentions,
                    video-views: video-views,
                    update-frequency: update-frequency
                })
            )
            (ok engagement-score)
        )
    )
)

(define-public (record-backing (campaign-id (string-ascii 64)) (amount uint))
    (let (
        (campaign-data (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR_CAMPAIGN_NOT_FOUND))
    )
        (asserts! (get is-active campaign-data) ERR_CAMPAIGN_ENDED)
        (asserts! (< block-height (get end-block campaign-data)) ERR_CAMPAIGN_ENDED)
        
        (let (
            (new-funding (+ (get current-funding campaign-data) amount))
            (new-backer-count (+ (get backer-count campaign-data) u1))
            (completion-rate (update-campaign-analytics campaign-id amount))
        )
            (map-set campaigns 
                { campaign-id: campaign-id }
                (merge campaign-data {
                    current-funding: new-funding,
                    backer-count: new-backer-count
                })
            )
            (ok completion-rate)
        )
    )
)

(define-public (get-success-prediction (campaign-id (string-ascii 64)))
    (let (
        (campaign-data (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR_CAMPAIGN_NOT_FOUND))
        (probability (predict-success-probability campaign-id))
    )
        (ok {
            success-probability: probability,
            current-completion: (* (/ (get current-funding campaign-data) (get funding-goal campaign-data)) u100),
            success-score: (get success-score campaign-data),
            engagement-score: (get engagement-score campaign-data),
            recommendation: (if (> probability SUCCESS_THRESHOLD) "high-potential" "needs-optimization")
        })
    )
)

(define-public (finalize-campaign (campaign-id (string-ascii 64)))
    (let (
        (campaign-data (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR_CAMPAIGN_NOT_FOUND))
    )
        (asserts! (is-campaign-owner campaign-id) ERR_UNAUTHORIZED)
        (asserts! (>= block-height (get end-block campaign-data)) ERR_INVALID_PARAMETERS)
        
        (let (
            (was-successful (>= (get current-funding campaign-data) (get funding-goal campaign-data)))
            (creator (get creator campaign-data))
        )
            (map-set campaigns 
                { campaign-id: campaign-id }
                (merge campaign-data { is-active: false })
            )
            
            (if was-successful
                (begin
                    (var-set successful-campaigns (+ (var-get successful-campaigns) u1))
                    (update-creator-success creator true (get current-funding campaign-data))
                )
                (update-creator-success creator false u0)
            )
            
            (ok was-successful)
        )
    )
)

(define-private (update-creator-success (creator principal) (success bool) (amount uint))
    (let (
        (current-history (default-to 
            { total-campaigns: u0, successful-campaigns: u0, total-raised: u0, avg-success-rate: u0, reputation-score: u50 }
            (map-get? creator-history { creator: creator })
        ))
        (new-total (+ (get total-campaigns current-history) u1))
        (new-successful (if success (+ (get successful-campaigns current-history) u1) (get successful-campaigns current-history)))
        (new-raised (+ (get total-raised current-history) amount))
        (new-rate (if (> new-total u0) (/ (* new-successful u100) new-total) u0))
    )
        (map-set creator-history
            { creator: creator }
            {
                total-campaigns: new-total,
                successful-campaigns: new-successful,
                total-raised: new-raised,
                avg-success-rate: new-rate,
                reputation-score: (+ u50 (/ new-rate u2))
            }
        )
    )
)

;; read-only functions
(define-read-only (get-campaign-details (campaign-id (string-ascii 64)))
    (map-get? campaigns { campaign-id: campaign-id })
)

(define-read-only (get-campaign-analytics (campaign-id (string-ascii 64)))
    (map-get? campaign-analytics { campaign-id: campaign-id })
)

(define-read-only (get-creator-history (creator principal))
    (map-get? creator-history { creator: creator })
)

(define-read-only (get-platform-stats)
    (ok {
        total-campaigns: (var-get total-campaigns),
        successful-campaigns: (var-get successful-campaigns),
        success-rate: (if (> (var-get total-campaigns) u0) 
                        (/ (* (var-get successful-campaigns) u100) (var-get total-campaigns))
                        u0),
        platform-fee-rate: (var-get platform-fee-rate)
    })
)
