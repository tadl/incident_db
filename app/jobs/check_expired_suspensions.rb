class CheckExpiredSuspensions
  include Sidekiq::Job

  CATCH_UP_DAYS = 7

  def perform
    return unless IncidentMailer.perform_deliveries
    return if IncidentMailer.suspension_expiration_recipients.empty?

    today = Date.current
    expiration_dates = (today - CATCH_UP_DAYS)...today
    Suspension.published.where(until: expiration_dates, expired_email_sent: [false, nil]).includes(:patron).find_each do |suspension|
      deliver_if_latest(suspension, expiration_dates)
    end
  end

  private

  def deliver_if_latest(suspension, expiration_dates)
    patron = suspension.patron
    patron&.with_lock do
      latest = patron.suspensions.published.where.not(until: nil).order(until: :desc, id: :desc).first
      next unless latest&.id == suspension.id

      latest.with_lock do
        next if latest.expired_email_sent? || !expiration_dates.cover?(latest.until) || !latest.incident&.published?

        IncidentMailer.suspension_expired(latest).deliver_now
        latest.update_columns(expired_email_sent: true)
      end
    end
  rescue ActiveRecord::RecordNotFound
    # The patron or suspension was removed after the scan.
  end
end
