#!/usr/bin/env ruby
require 'xcodeproj'

project_path = File.expand_path('../ios/App/App.xcodeproj', __dir__)
project = Xcodeproj::Project.open(project_path)

app_target = project.targets.find { |t| t.name == 'App' }
raise 'App target not found' unless app_target

app_group = project.main_group['App'] || project.main_group.find_subpath('App', false)
raise 'App group not found' unless app_group

def ensure_file(group, target, relative_path, kind)
  existing = group.files.find { |f| f.path == relative_path }
  ref = existing || group.new_file(relative_path)
  case kind
  when :source
    unless target.source_build_phase.files_references.include?(ref)
      target.add_file_references([ref])
    end
  when :header
    # Bridging header should not be in any build phase; it's referenced via build setting
  end
  ref
end

ensure_file(app_group, app_target, 'LiveStreamPlugin.swift', :source)
ensure_file(app_group, app_target, 'LiveStreamPlugin.m', :source)
ensure_file(app_group, app_target, 'App-Bridging-Header.h', :header)

app_target.build_configurations.each do |config|
  config.build_settings['SWIFT_OBJC_BRIDGING_HEADER'] = 'App/App-Bridging-Header.h'
  config.build_settings['SWIFT_VERSION'] ||= '5.0'
  config.build_settings['CLANG_ENABLE_MODULES'] ||= 'YES'
end

# Add HaishinKit Swift Package dependency
package_url = 'https://github.com/HaishinKit/HaishinKit.swift'
existing_pkg = project.root_object.package_references.find do |ref|
  ref.respond_to?(:repositoryURL) && ref.repositoryURL == package_url
end

unless existing_pkg
  pkg_ref = project.new(Xcodeproj::Project::Object::XCRemoteSwiftPackageReference)
  pkg_ref.repositoryURL = package_url
  pkg_ref.requirement = { 'kind' => 'upToNextMajorVersion', 'minimumVersion' => '1.9.5' }
  project.root_object.package_references << pkg_ref

  product_dep = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
  product_dep.package = pkg_ref
  product_dep.product_name = 'HaishinKit'
  app_target.package_product_dependencies << product_dep

  # Add to Frameworks build phase as well
  frameworks_phase = app_target.frameworks_build_phase
  build_file = project.new(Xcodeproj::Project::Object::PBXBuildFile)
  build_file.product_ref = product_dep
  frameworks_phase.files << build_file

  puts 'Added HaishinKit SPM dependency'
else
  puts 'HaishinKit SPM dependency already present'
end

project.save
puts 'Project updated.'
