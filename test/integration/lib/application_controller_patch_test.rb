# frozen_string_literal: true

require File.expand_path('../../../test_helper', __FILE__)

class ApplicationControllerPatchTest < Redmine::IntegrationTest
  def setup
    @filter_rule = FilterRule.find_or_default
    @filter_rule.allowed_ips = '11.22.33.0/24'
    @filter_rule.admin_remote_ip = '11.22.33.1'
    @filter_rule.save!
  end

  def test_access_success_without_filter
    assert @filter_rule.delete
    ActionDispatch::Request.any_instance.stubs(:remote_ip).returns('11.22.32.44')

    get '/login'
    assert_response :success
  end

  def test_access_success_with_filter
    ActionDispatch::Request.any_instance.stubs(:remote_ip).returns('11.22.33.44')

    get '/login'
    assert_response :success
  end

  def test_access_forbidden
    invalid_address = '11.22.32.44'
    ActionDispatch::Request.any_instance.stubs(:remote_ip).returns(invalid_address)

    get '/login'
    assert_response :forbidden
    assert_select 'div.forbidden p.message', :text => I18n.translate(:notice_forbidden_access_from_your_ip, :ip => invalid_address)
    assert_select 'div.forbidden p.info', :text => "Remote Address: #{invalid_address}"
  end

  def test_api_access_forbidden
    invalid_address = '11.22.32.44'
    ActionDispatch::Request.any_instance.stubs(:remote_ip).returns(invalid_address)

    get '/projects.json'
    assert_response :forbidden
    assert_equal '', response.body

    get '/projects.xml'
    assert_response :forbidden
    assert_equal '', response.body

    get '/projects.csv'
    assert_response :forbidden
    assert_equal '', response.body
  end

  def test_blocked_ip_cannot_distinguish_valid_and_invalid_api_credentials
    ActionDispatch::Request.any_instance.stubs(:remote_ip).returns('11.22.32.44')
    user = User.generate! { |u| u.password = 'my_password' }
    key = user.api_key

    with_settings :rest_api_enabled => '1', :login_required => '1' do
      %w(json xml).each do |format|
        [['my_password', key], ['wrong_password', 'invalid_api_key']].each do |password, api_key|
          api_credentials(user.login, password, api_key).each do |options|
            get "/users/current.#{format}", **options
            assert_response :forbidden
            assert_equal '', response.body
            assert_nil response.headers['WWW-Authenticate']
          end
        end
      end
    end
  end

  def test_blocked_ip_does_not_attempt_authentication
    ActionDispatch::Request.any_instance.stubs(:remote_ip).returns('11.22.32.44')
    ApplicationController.any_instance.expects(:find_current_user).never
    User.expects(:try_to_login!).never

    with_settings :rest_api_enabled => '1', :login_required => '1' do
      get '/users/current.json', :headers => credentials('jsmith', 'jsmith')
      assert_response :forbidden

      post '/login', :params => {:username => 'jsmith', :password => 'jsmith'}
      assert_response :forbidden
      assert_nil session[:user_id]
    end
  end

  def test_allowed_ip_can_authenticate_with_api_credentials
    ActionDispatch::Request.any_instance.stubs(:remote_ip).returns('11.22.33.44')
    user = User.generate! { |u| u.password = 'my_password' }
    key = user.api_key

    with_settings :rest_api_enabled => '1', :login_required => '1' do
      %w(json xml).each do |format|
        api_credentials(user.login, 'my_password', key).each do |options|
          get "/users/current.#{format}", **options
          assert_response :success
        end
        api_credentials(user.login, 'wrong_password', 'invalid_api_key').each do |options|
          get "/users/current.#{format}", **options
          assert_response :unauthorized
        end
      end
    end
  end

  def test_allowed_ip_can_log_in
    ActionDispatch::Request.any_instance.stubs(:remote_ip).returns('11.22.33.44')

    log_user('jsmith', 'jsmith')
  end

  def test_blocked_html_request_uses_anonymous_localization
    ActionDispatch::Request.any_instance.stubs(:remote_ip).returns('11.22.32.44')

    with_settings :default_language => 'en', :force_default_language_for_anonymous => '0' do
      with_locale 'en' do
        get '/login', :headers => {'Accept-Language' => 'ja'}
        assert_response :forbidden
        assert_select 'html[lang=ja]'
        assert_select 'p.message', :text => I18n.t(:notice_forbidden_access_from_your_ip, :ip => '11.22.32.44', :locale => 'ja')
      end
    end
  end

  def test_ip_check_refreshes_cached_settings
    ActionDispatch::Request.any_instance.stubs(:remote_ip).returns('11.22.33.44')
    assert FilterRule.valid_access?('11.22.33.44')

    @filter_rule.allowed_ips = '22.33.44.0/24'
    # Simulate another process changing the rule without clearing this process's cache.
    Setting.where(:id => @filter_rule.id).update_all(:value => @filter_rule[:value], :updated_on => 1.second.from_now)

    get '/login'
    assert_response :forbidden

    @filter_rule.allowed_ips = '11.22.33.0/24'
    Setting.where(:id => @filter_rule.id).update_all(:value => @filter_rule[:value], :updated_on => 2.seconds.from_now)

    get '/login'
    assert_response :success
  end

  private

  def api_credentials(login, password, api_key)
    [
      {:headers => credentials(login, password)},
      {:headers => credentials(api_key, 'X')},
      {:headers => {'X-Redmine-API-Key' => api_key}},
      {:params => {:key => api_key}}
    ]
  end
end
