import com.android.build.gradle.AppExtension

val android = project.extensions.getByType(AppExtension::class.java)

android.apply {
    flavorDimensions("flavor-type")

    productFlavors {
        create("staging") {
            dimension = "flavor-type"
            applicationId = "com.mohager.peekshot.stg"
            resValue(type = "string", name = "app_name", value = "Peekshot Stg")
        }
        create("prod") {
            dimension = "flavor-type"
            applicationId = "com.mohager.peekshot"
            resValue(type = "string", name = "app_name", value = "Peekshot")
        }
    }

    buildFeatures.resValues = true
}